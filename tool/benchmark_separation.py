"""Reproduce the four-stem comparison using SigSep's seven-second test clips.

Prepare expects the published ZIP. Internal float waveforms remain in .work.
Run modes separately so a failed model or interrupted run can be resumed.
"""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import time
import zipfile

import numpy as np
from scipy.io import wavfile
from scipy.signal import resample_poly

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / ".work/separation"
STEMS = ("vocals", "bass", "drums", "other")
ARCHIVE_URL = "https://zenodo.org/records/3270814/files/MUSDB18-7-STEMS.zip"
ARCHIVE_MD5 = "dc2bdfac5b46ce742bd60009866758a5"
CLIP_SECONDS = 5.5
CLIP_START = 0.5
SAMPLES = int(CLIP_SECONDS * 44100)


def checksum(path, algorithm="sha256"):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, algorithm).hexdigest()


def prepare():
    archive = WORK / "MUSDB18-7-STEMS.zip"
    if checksum(archive, "md5") != ARCHIVE_MD5:
        raise RuntimeError("Archive checksum differs from the Zenodo record")
    input_dir = WORK / "original"
    input_dir.mkdir(exist_ok=True)
    with zipfile.ZipFile(archive) as z:
        files = sorted((n for n in z.namelist() if n.startswith("test/") and n.endswith(".stem.mp4")),
                       key=str.casefold)
        if len(files) != 50:
            raise RuntimeError("Unexpected MUSDB test split")
        paths = []
        for n in files[:20]:
            file = input_dir / Path(n).name
            file.write_bytes(z.read(n))
            paths.append(file)
    ffmpeg = shutil.which("ffmpeg") or next((WORK / "deps/imageio_ffmpeg/binaries").glob("ffmpeg*.exe"), None)
    if ffmpeg is None:
        raise FileNotFoundError("Install ffmpeg on PATH, or imageio-ffmpeg under .work/separation/deps")
    manifest = []
    for i, path in enumerate(paths):
        name = path.name.removesuffix(".stem.mp4")
        dst = WORK / "tracks" / f"{i + 1:02}"
        dst.mkdir(exist_ok=True, parents=True)
        # MUSDB STEM container ordering as documented by SigSep, mixture first.
        args = [ffmpeg, "-v", "error", "-y", "-i", str(path)]
        for track, source in enumerate(("mixture", "drums", "bass", "other", "vocals")):
            args += ["-map", f"0:a:{track}", "-ss", str(CLIP_START), "-t", str(CLIP_SECONDS), "-ar", "44100", "-ac", "2",
                     "-c:a", "pcm_f32le", str(dst / f"{source}.wav")]
        subprocess.run(args, check=True)
        for source in ("mixture", *STEMS):
            sr, decoded = wavfile.read(dst / f"{source}.wav")
            if sr != 44100 or decoded.shape != (SAMPLES, 2):
                raise ValueError((name, source, sr, decoded.shape))
        manifest.append({"id": dst.name, "title": name, "stem_mp4_sha256": checksum(path)})
    (WORK / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"Prepared {len(manifest)} test songs, {SAMPLES} samples each.")


def mono_reference(wave):
    return resample_poly(wave.mean(axis=1, dtype=np.float64), 1, 2)


def si_sdr(estimated, reference):
    """Zero-mean SI-SDR, float64; reject silent ground truth explicitly."""
    truth = reference - np.mean(reference)
    prediction = estimated - np.mean(estimated)
    energy = np.dot(truth, truth)
    if energy <= 1e-10:
        raise ValueError("silent reference")
    target = truth * (np.dot(prediction, truth) / energy)
    noise = prediction - target
    return float(10 * np.log10((np.dot(target, target) + 1e-20) / (np.dot(noise, noise) + 1e-20)))


def native(mode, dst):
    probe = WORK / "probe/msvc/Release/probe.exe"
    output = dst / mode
    subprocess.run([str(probe), str(int(mode == "precise")), str(dst / "mixture.wav"),
                    str(ROOT / "assets/models"), str(output)], check=True)
    return read_native(mode, dst)


def read_native(mode, dst):
    output = dst / mode
    stems = [np.fromfile(output / f"{i}.f32", dtype="<f4").astype(np.float64)
             for i in range(5 if mode == "lite" else 6)]
    vocals, bass, piano, other, *remaining = stems
    return (vocals, bass, remaining[-1], piano + other + (0 if mode == "lite" else remaining[0]))


def load_subroformer():
    import sys
    import torch
    sys.path.insert(0, str(WORK / "SubRoformer"))
    from subroformer.inference.engine import load_separator, separate_audio
    torch.set_num_threads(4)
    torch.set_num_interop_threads(1)
    cfg = WORK / "SubRoformer/subroformer/configs/sbroformer_base_4stem.yaml"
    weights = WORK / "base-fp16.safetensors"
    if checksum(weights) != "1cdcafa9fd84a0a78df71b159c8896040a57d1ab5d6c783154c078952521ad0b":
        raise RuntimeError("SubRoFormer checkpoint checksum mismatch")
    model, config = load_separator(cfg, weights, "cpu", local_files_only=True, preserve_dtype=False)
    def run(stereo):
        # The 48 kHz model consumes the same master. All reported signals use
        # the common mono 22.05 kHz projection employed in the app pipeline.
        signal = resample_poly(stereo.T, 160, 147, axis=-1)
        output = separate_audio(model, signal, config, hop_ratio=4, batch_size=1)
        return tuple(resample_poly(output[s].mean(axis=0, dtype=np.float64), 147, 320) for s in STEMS)
    return run


def run_mode(mode, limit):
    manifest = json.loads((WORK / "manifest.json").read_text(encoding="utf-8"))
    sub = load_subroformer() if mode == "subroformer" else None
    if sub:
        print("SubRoFormer weights loaded", flush=True)
    scores = WORK / "results"
    scores.mkdir(exist_ok=True)
    for item in manifest[:limit]:
        saved = scores / f"{item['id']}_{mode}.json"
        if saved.is_file():
            continue
        dst = WORK / "tracks" / item["id"]
        stereo = wavfile.read(dst / "mixture.wav")[1]
        mixture = mono_reference(stereo)
        start = time.perf_counter()
        estimates = sub(stereo) if sub else native(mode, dst)
        elapsed = time.perf_counter() - start
        rows = []
        for stem, estimate in zip(STEMS, estimates, strict=True):
            ref = mono_reference(wavfile.read(dst / (stem + ".wav"))[1])
            if estimate.shape != ref.shape or not np.all(np.isfinite(estimate)):
                raise ValueError((item["title"], mode, stem, estimate.shape, ref.shape))
            score = si_sdr(estimate, ref)
            baseline = si_sdr(mixture, ref)
            rows.append({**item, "model": mode, "stem": stem, "si_sdr_db": score,
                         "mix_si_sdr_db": baseline, "si_sdri_db": score - baseline,
                         "seconds": elapsed})
        temp = saved.with_suffix(".tmp")
        temp.write_text(json.dumps(rows, ensure_ascii=False), encoding="utf-8")
        temp.replace(saved)
        print(f"{item['id']} {mode:<12} {elapsed:.1f}s  SI-SDRi "
              + " / ".join(f"{r['si_sdri_db']:.2f}" for r in rows), flush=True)


def export():
    models = ("lite", "precise", "subroformer")
    manifest = json.loads((WORK / "manifest.json").read_text(encoding="utf-8"))
    rows = [row for path in sorted((WORK / "results").glob("*.json"))
            for row in json.loads(path.read_text(encoding="utf-8"))]
    expected = {(clip["id"], clip["stem_mp4_sha256"], m, stem)
                for clip in manifest for m in models for stem in STEMS}
    observed = {(r["id"], r["stem_mp4_sha256"], r["model"], r["stem"]) for r in rows}
    if len(rows) != 240 or observed != expected:
        raise ValueError(f"Expected all 240 unique outputs from the verified files, received {len(rows)}")
    for r in rows:
        if not all(np.isfinite(r[k]) for k in ("si_sdr_db", "mix_si_sdr_db", "si_sdri_db", "seconds")):
            raise ValueError(f"Non-finite metric for {r['title']}, {r['model']}, {r['stem']}")
        if not np.isclose(r["si_sdr_db"] - r["mix_si_sdr_db"], r["si_sdri_db"], atol=1e-10, rtol=0):
            raise ValueError(f"Inconsistent improvement for {r['title']}, {r['model']}, {r['stem']}")
    names = ("轻量五声部", "精细六声部", "SubRoFormer")
    def scores(model, key):
        matrix = {(r["id"], r["stem"]): r[key] for r in rows if r["model"] == model}
        return np.array([[matrix[(f"{i:02}", s)] for s in STEMS] for i in range(1, 21)])
    delta = {m: scores(m, "si_sdri_db") for m in models}
    text = ["| 运行模式 | 人声 | 贝斯 | 鼓 | 其他 | 四轨等权均值 |",
            "| --- | ---: | ---: | ---: | ---: | ---: |"]
    for m, name in zip(models, names):
        d = delta[m]
        values = " | ".join(f"{v:+.2f}" for v in (*d.mean(axis=0), d.mean()))
        text.append(f"| {name} | {values} |")
    text += ["", "以上为相较同段原混音的平均改善量（SI-SDRi，单位 dB）。原始分离质量和逐段运行耗时如下。", "",
             "| 运行模式 | 人声 SI-SDR | 贝斯 | 鼓 | 其他 | 单段耗时中位数 | 20 段累计耗时 |",
             "| --- | ---: | ---: | ---: | ---: | ---: | ---: |"]
    for m, name in zip(models, names):
        values = " | ".join(f"{v:.2f}" for v in scores(m, "si_sdr_db").mean(axis=0))
        times = scores(m, "seconds")[:, 0]
        minutes, seconds = divmod(round(float(times.sum())), 60)
        text.append(f"| {name} | {values} | {np.median(times):.2f} 秒 | {minutes} 分 {seconds} 秒 |")
    text += ["", "每种模式共 80 个带独立参考的声部输出（20 段 × 4 轨）。**目标占优率**是 SI-SDR 大于 0 dB 的输出比例，表示预测中与指定参考成比例的目标能量高于剩余误差能量。**改善率**是 SI-SDRi 大于 0 dB 的比例，表示分轨比直接使用原混音更接近目标。这两项都不需要逐音标注。", "",
             "| 运行模式 | 目标占优率 | 相对混音改善率 |",
             "| --- | ---: | ---: |"]
    for m, name in zip(models, names):
        dominant = np.count_nonzero(scores(m, "si_sdr_db") > 0)
        positive = np.count_nonzero(delta[m] > 0)
        text.append(f"| {name} | {dominant} / 80（{dominant / 80:.2%}） | {positive} / 80（{positive / 80:.2%}） |")
    text += ["", "同一曲段对四轨等权平均，配对后计算模型间的改善差值。下表区间按整段重抽 10,000 次求百分位数（固定种子 20261125），反映这批样本的差异，不能外推到所有曲风。", "",
             "| 比较 | 平均差（dB） | 95% 自助区间（dB） | 前者领先曲段 |",
             "| --- | ---: | ---: | ---: |"]
    idx = np.random.default_rng(20261125).integers(0, 20, size=(10000, 20))
    for a, b in [(1, 0), (2, 0), (2, 1)]:
        diff = (delta[models[a]] - delta[models[b]]).mean(axis=1)
        low, high = np.quantile(diff[idx].mean(axis=1), [.025, .975])
        text.append(f"| {names[a]} 相对 {names[b]} | {diff.mean():+.2f} | {low:+.2f} 至 {high:+.2f} | {sum(diff>0)} / 20 |")
    text += ["", "### 各曲段的四轨平均 SI-SDRi（dB）", "",
             "点击曲名可打开此次评分使用的本机 5.5 秒立体声混音。每首的同一目录中还备有独立参考轨 `vocals.wav`（人声）、`bass.wav`（贝斯）、`drums.wav`（鼓）和 `other.wav`（其他）。", "",
             "| ID | 归档中的录音名 | 轻量五声部 | 精细六声部 | SubRoFormer |",
             "| --- | --- | ---: | ---: | ---: |"]
    for i, clip in enumerate(manifest):
        local_mix = f"[{clip['title']}](../.work/separation/tracks/{clip['id']}/mixture.wav)"
        text.append(f"| {clip['id']} | {local_mix} | "
                    + " | ".join(f"{delta[m][i].mean():+.2f}" for m in models) + " |")
    text += ["", "### 应用输出的声部身份", "",
             "另外保留了应用两种模式的分轨波形，对每条预测同时算其与四条参考轨的 SI-SDR，选分数最高的参考轨并核对声部标签。每条预测独立匹配，不用互斥分配强制得到正确标签。此项只区分四种粗声部，命中率仍不表示音准或逐音正确率。", "",
             "| 模式 | 人声 | 贝斯 | 鼓 | 其他 | 合计 |", "| --- | ---: | ---: | ---: | ---: | ---: |"]
    identity = {}
    for m, name in zip(models[:2], names[:2]):
        hits = np.zeros(4, dtype=int)
        for clip in manifest:
            dst = WORK / "tracks" / clip["id"]
            refs = [mono_reference(wavfile.read(dst / (s + ".wav"))[1]) for s in STEMS]
            for i, estimate in enumerate(read_native(m, dst)):
                comparisons = [si_sdr(estimate, reference) for reference in refs]
                best = int(np.argmax(comparisons))
                identity[(clip["id"], m, STEMS[i])] = STEMS[best], comparisons[best]
                if best == i:
                    hits[i] += 1
        summary = " | ".join(f"{n} / 20" for n in hits)
        text.append(f"| {name} | {summary} | {hits.sum()} / 80（{hits.sum() / 80:.2%}） |")
    with (ROOT / "docs/separation-results.csv").open("w", encoding="utf-8-sig", newline="") as f:
        extras = ["closest_reference", "closest_si_sdr_db", "source_url", "start_in_excerpt_seconds", "seconds_per_clip"]
        writer = csv.DictWriter(f, fieldnames=list(rows[0]) + extras)
        writer.writeheader()
        for row in rows:
            label, score = identity.get((row["id"], row["model"], row["stem"]), ("", ""))
            writer.writerow({**row, "closest_reference": label, "closest_si_sdr_db": score,
                             "source_url": ARCHIVE_URL, "start_in_excerpt_seconds": CLIP_START,
                             "seconds_per_clip": CLIP_SECONDS})
    report = ROOT / "docs/separation-benchmark.md"
    contents = report.read_text(encoding="utf-8")
    before, tail = contents.split("<!-- run-results -->")
    _, after = tail.split("<!-- end-results -->")
    report.write_text(before + "<!-- run-results -->\n\n" + "\n".join(text)
                      + "\n\n<!-- end-results -->" + after, encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["prepare", "lite", "precise", "subroformer", "export"])
    parser.add_argument("--limit", type=int, default=20)
    args = parser.parse_args()
    if args.mode == "prepare":
        prepare()
    elif args.mode == "export":
        export()
    else:
        run_mode(args.mode, args.limit)
