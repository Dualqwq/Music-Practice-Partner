import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../main.dart' show PageBody;
import '../audio/device.dart';
import '../audio/music.dart';
import '../score/reader.dart';
import '../score/cloud.dart';
import '../score/sheet.dart';
import '../score/book.dart';
import '../score/library.dart';
import '../score/image_import.dart';
import '../score/print_source.dart';
import '../settings.dart';
import 'jianpu_score.dart';
import 'score_range.dart';
import 'score_review.dart';
import 'score_library_page.dart';
import 'score_editor.dart';
import 'score_print_preview.dart';
import 'style.dart';

class ScorePage extends StatefulWidget {
  const ScorePage({
    super.key,
    this.visible = true,
    this.a4 = 440,
    this.provider = CloudProvider.gemini,
    this.cloudEnabled = false,
    this.pickImages,
    this.pickText,
    this.saveBook,
    this.library,
    this.readImage = readScoreImage,
    this.audio,
  });
  final ScoreLibrary? library;
  final Future<ScoreDraft> Function(String path) readImage;
  final ScoreAudioOutput? audio;
  final CloudProvider provider;
  final bool cloudEnabled;
  final Future<List<ImportedFile>> Function()? pickImages;
  final Future<ImportedFile?> Function()? pickText;
  final Future<String?> Function(String contents)? saveBook;
  final bool visible;
  final double a4;
  @override
  State<ScorePage> createState() => _ScorePageState();
}

enum _ImageAction { newBook, append, review }

// Queued appends share this destination, even before its first save assigns an ID.
class _ImageDestination {
  _ImageDestination([this.id]);
  String? id;
  ScoreBook? unsaved;
}

class _ImageRequest {
  _ImageRequest(
    this.action,
    this.destination,
    this.session,
    this.revision,
    this.activity,
    this.wasPlaying,
    this.tonic,
    this.bpm,
    this.title,
  );
  final _ImageAction action;
  final _ImageDestination destination;
  final turn = Completer<void>();
  List<String> names = const [];
  int startedPages = 0;
  final int session, revision, activity, tonic, bpm;
  final bool wasPlaying;
  final String title;
  String? hint;
}

typedef _ImageNotice = ({String message, LibraryEntry? entry, int firstPage});

class _ScorePageState extends State<ScorePage> with WidgetsBindingObserver {
  ScoreLibrary get library => widget.library ?? ScoreLibrary.instance;
  LibraryEntry? activeBook;
  int savedRevision = -1;
  Timer? saveTimer;
  final device = AudioDevice.instance;
  ScoreAudioOutput get audio => widget.audio ?? device;
  final editor = TextEditingController(
    text: "1 2_ 3_ 5 1. | 6 5 3 - |\n2_ 3__ 2__ 1 6, 5, | 2 - 1 - |",
  );
  final speedInput = TextEditingController(text: '80');
  final speedFocus = FocusNode();
  int tonic = 62;
  int bpm = 80;
  Timbre timbre = Timbre.bowed;
  ScoreVoice scoreVoice = ScoreVoice.both;
  bool playing = false, rendering = false, pickingImages = false;
  Completer<void>? _foreground, _appendCommit;
  bool get busy => _foreground != null;
  set busy(bool value) {
    if (value) {
      _foreground ??= Completer<void>();
    } else {
      final done = _foreground;
      _foreground = null;
      done?.complete();
    }
  }

  int _document = 0, _activity = 0;
  final _imageQueue = ListQueue<_ImageRequest>();
  final _imageNotices = ListQueue<_ImageNotice>();
  _ImageDestination _displayedDestination = _ImageDestination();
  _ImageRequest? get _imageRequest => _imageQueue.firstOrNull;
  _ImageRequest? get _pendingNewBook => _imageQueue
      .where(
        (job) => job.action == _ImageAction.newBook && job.names.isNotEmpty,
      )
      .firstOrNull;
  ({ScoreSheet page, ScoreDraft draft, void Function() check})? _reviewResult;
  bool get _canPickImages => !pickingImages && (!busy || rendering);
  bool get _canReview => _canPickImages && _imageQueue.isEmpty;
  final sheets = <ScoreSheet>[];
  final previousCloud = <ScoreSheet, ScoreSheet>{};
  int page = 0;
  SourceNote? cursor;
  final editorFocus = FocusNode();
  final sourcePanel = ExpansibleController();
  final reviewKey = GlobalKey();
  ScoreSheet? get sheet => sheets.isEmpty ? null : sheets[page];
  ImportedFile? get picture => sheet?.file;
  ScoreDraft? get imageDraft => sheet?.draft;
  List<int> pageOffsets = [];
  List<int> pageKeys = [];
  List<Score?> pageScores = [];
  String textName = '文字谱';
  bool legacyDots = false;
  ScoreDisplay display = ScoreDisplay.numbered;
  Score? score;
  final unresolvedEvents = <int>[];
  NoteRange? selection, barWindow;
  late String editorText;
  String? imageStatus, status, notationError;
  File? generated;
  int revision = 0, generatedRevision = -1;
  int playRequest = 0;
  Timer? ticker;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    editorText = editor.text;
    _parse();
    editor.addListener(_changed);
  }

  @override
  void didUpdateWidget(ScorePage old) {
    super.didUpdateWidget(old);
    if (old.a4 != widget.a4) {
      playRequest++;
      revision++;
      _stop();
    }
    if (old.visible && !widget.visible) {
      _activity++;
      playRequest++;
      _stop();
    }
    if (old.cloudEnabled && !widget.cloudEnabled ||
        old.provider != widget.provider) {
      _reviewResult = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    saveTimer?.cancel();
    unawaited(_backgroundSave());
    busy = false;
    for (final job in _imageQueue) {
      if (!job.turn.isCompleted) job.turn.complete();
    }
    _imageQueue.clear();
    _stop();
    editor.dispose();
    editorFocus.dispose();
    sourcePanel.dispose();
    for (final s in sheets) {
      unawaited(s.file?.release());
    }
    speedFocus.dispose();
    speedInput.dispose();
    super.dispose();
  }

  void _changed() {
    if (editorText == editor.text) return;
    update(() {
      editorText = editor.text;
      sheet?.edit(editorText);
      _parse();
    });
  }

  void _parse() {
    unresolvedEvents.clear();
    try {
      late final Score parsed;
      pageOffsets = [];
      pageKeys = [];
      pageScores = [];
      if (sheets.isEmpty) {
        parsed = Score.parse(
          editorText,
          tonic: tonic,
          legacyDots: legacyDots,
          keepMarks: true,
        );
      } else {
        final all = <ScoreNote>[];
        final bars = <ScoreMeasure>[];
        var beatsSoFar = 0.0;
        var useTonic = tonic, lastMeasure = 0;
        String? invalid;
        for (var i = 0; i < sheets.length; i++) {
          final current = sheets[i];
          pageOffsets.add(all.length);
          useTonic = current.effectiveTonic(useTonic);
          pageKeys.add(useTonic);
          try {
            final section = current.read(useTonic, legacyDots);
            pageScores.add(section);
            final eventOffset = all.length;
            unresolvedEvents.addAll(
              section.marks
                  .where((m) => m.spelling.startsWith('?'))
                  .map((m) => eventOffset + m.event),
            );
            final joined = current.joinsPreviousBar && bars.isNotEmpty;
            if (joined) {
              final prior = bars.removeLast(), next = section.measures.first;
              bars.add(
                ScoreMeasure(
                  prior.first,
                  next.end + eventOffset,
                  prior.fromBeat,
                  beatsSoFar + next.toBeat,
                ),
              );
              lastMeasure--;
            }
            bars.addAll(
              section.measures
                  .skip(joined ? 1 : 0)
                  .map(
                    (b) => ScoreMeasure(
                      b.first + eventOffset,
                      b.end + eventOffset,
                      b.fromBeat + beatsSoFar,
                      b.toBeat + beatsSoFar,
                    ),
                  ),
            );
            beatsSoFar += section.beats;
            all.addAll(
              section.notes.map(
                (n) => ScoreNote(
                  n.midi,
                  n.beats,
                  notation: n.notation,
                  head: n.head,
                  ornament: n.ornament,
                  lowerPitches: n.lowerPitches,
                  voices: n.voices,
                  staff: n.staff,
                  printedAccidental: n.printedAccidental,
                  measure: n.measure + lastMeasure,
                ),
              ),
            );
            // The last printed bar can consist entirely of continuation dashes.
            lastMeasure += section.marks.last.measure;
          } on FormatException catch (e) {
            pageScores.add(null);
            invalid ??= '第 ${i + 1} 页 · ${e.message}';
          }
        }
        final offsets = {
          for (var i = 0; i < sheets.length; i++) sheets[i]: pageOffsets[i],
        };
        final arcs = <ScoreArc>[];
        for (final p in sheets) {
          for (final a in p.arcs) {
            final start = a.start.event,
                end = a.end.event,
                endOffset = offsets[a.end.page];
            if (start == null || end == null || endOffset == null) continue;
            final first = offsets[p]! + start, last = endOffset + end;
            if (first < last && last < all.length) {
              arcs.add(ScoreArc(first, last, a.kind));
            }
          }
        }
        for (var i = 0; i < pageScores.length; i++) {
          final p = pageScores[i];
          if (p == null) continue;
          final offset = pageOffsets[i];
          pageScores[i] = Score(
            p.notes,
            tonic: p.tonic,
            marks: p.marks,
            measures: p.measures,
            arcs: [
              for (final a in arcs)
                if (a.last >= offset && a.first < offset + p.notes.length)
                  ScoreArc(a.first - offset, a.last - offset, a.kind),
            ],
          );
        }
        if (invalid != null) throw FormatException(invalid);
        parsed = Score(all, measures: bars, arcs: arcs);
      }
      score = parsed;
      notationError = null;
      if (barWindow case final window?) {
        final end = window.end.clamp(1, parsed.measures.length);
        barWindow = (start: window.start.clamp(0, end - 1), end: end);
        final events = parsed.eventsForBars(barWindow!);
        selection = events == parsed.fullRange ? null : events;
      }
      final previous = selection;
      if (previous != null) {
        final end = previous.end.clamp(1, parsed.notes.length);
        final adjusted = (start: previous.start.clamp(0, end - 1), end: end);
        selection = adjusted == parsed.fullRange ? null : adjusted;
      }
    } on FormatException catch (e) {
      score = null;
      notationError = e.message;
    }
  }

  void _stop({bool releaseDevice = false}) {
    ticker?.cancel();
    if (playing || releaseDevice) audio.stop();
    playing = false;
  }

  void update(VoidCallback action) {
    _stop();
    setState(() {
      action();
      revision++;
      status = null;
    });
    _scheduleSave();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      saveTimer?.cancel();
      unawaited(_backgroundSave());
    }
  }

  ScoreBook _snapshot() => ScoreBook(
    sheets.isEmpty
        ? [ScoreSheet.fromText(textName, editorText)]
        : List.of(sheets),
    tonic: tonic,
    bpm: bpm,
    legacyDots: legacyDots,
    range: selection,
    measureRange: barWindow,
    display: display,
  );

  void _scheduleSave() {
    saveTimer?.cancel();
    if (activeBook != null) {
      saveTimer = Timer(const Duration(milliseconds: 650), _backgroundSave);
    }
  }

  Future<void> _persist() async {
    final store = library;
    final commit = _appendCommit;
    if (commit != null) await commit.future;
    final entry = activeBook, version = revision;
    if (entry == null || version == savedRevision) return;
    await store.save(_snapshot(), title: entry.name, id: entry.id);
    if (activeBook?.id == entry.id && version > savedRevision) {
      savedRevision = version;
    }
  }

  Future<void> _backgroundSave() async {
    try {
      await _persist();
    } catch (e) {
      if (mounted) setState(() => status = '保存谱库更改失败 · $e');
    }
  }

  void _display(ScoreBook book, LibraryEntry? entry, {int firstPage = 0}) {
    final old = List.of(sheets);
    if (_displayedDestination.unsaved != null) {
      _displayedDestination.unsaved = _snapshot();
    }
    _displayedDestination = _ImageDestination(entry?.id);
    _document++;
    _reviewResult = null;
    update(() {
      activeBook = entry;
      sheets
        ..clear()
        ..addAll(book.pages);
      previousCloud.clear();
      page = firstPage.clamp(0, sheets.length - 1);
      cursor = null;
      selection = book.range;
      barWindow = book.measureRange;
      tonic = book.tonic;
      bpm = book.bpm;
      speedInput.text = '$bpm';
      legacyDots = book.legacyDots;
      display =
          book.display ??
          (book.pages.any((p) => p.staff != null)
              ? ScoreDisplay.staff
              : ScoreDisplay.numbered);
      textName = entry?.name ?? book.pages.first.name;
      editorText = sheet!.text;
      editor.text = editorText;
      imageStatus = sheet!.draft.message;
      _parse();
    });
    savedRevision = revision;
    saveTimer?.cancel();
    for (final p in old) {
      unawaited(p.file?.release());
    }
  }

  Future<void> _browseLibrary() async {
    if (busy) return;
    _activity++;
    _stop();
    setState(() => busy = true);
    try {
      await _persist();
      if (!mounted) return;
      final chosen = await Navigator.push<LibraryEntry>(
        context,
        MaterialPageRoute(builder: (_) => ScoreLibraryPage(library)),
      );
      if (!mounted) return;
      final active = activeBook;
      final entry =
          chosen ?? (active == null ? null : await library.locate(active.id!));
      if (!mounted) return;
      if (entry != null && (chosen != null || active?.path != entry.path)) {
        final loaded = await library.open(entry.id!);
        if (mounted) {
          _display(
            loaded.book,
            loaded.entry,
            firstPage: chosen == null ? page : 0,
          );
        }
      } else if (entry == null && active != null) {
        _display(
          ScoreBook.decode(_snapshot().encode())!,
          null,
          firstPage: page,
        );
      }
    } catch (e) {
      if (mounted) tell(context, '读取谱库失败 · $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _afterScoreEdit() {
    update(() {
      if (cursor != null && !sheet!.notes.contains(cursor)) cursor = null;
      editorText = sheet!.text;
      editor.value = TextEditingValue(text: editorText);
      _parse();
    });
  }

  Future<void> _openScoreEditor([int? event]) async {
    if (busy) return;
    _activity++;
    final pages = _snapshot().pages;
    var key = tonic;
    for (var i = 0; i < pages.length; i++) {
      try {
        key = pages[i].effectiveTonic(key);
        pages[i].read(key, legacyDots);
      } on FormatException catch (e) {
        tell(context, '第 ${i + 1} 页 · ${e.message}');
        return;
      }
    }
    if (sheets.isEmpty) {
      update(() {
        sheets.addAll(pages);
        page = 0;
        _parse();
      });
    }
    _stop();
    final initial =
        event ??
        (cursor == null ? null : sheet!.eventAt(cursor!)) ??
        pageScores[page]?.marks
            .where((m) => m.end > editor.selection.start)
            .firstOrNull
            ?.event ??
        0;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ScoreEditorPage(
          pages: List.of(sheets),
          tonic: tonic,
          legacy: legacyDots,
          initialPage: page,
          initialEvent: initial,
          onChanged: _afterScoreEdit,
        ),
      ),
    );
  }

  Future<void> _saveWholeScore() async {
    if (busy) return;
    _activity++;
    final result = await showDialog<({String name, String path})>(
      context: context,
      builder: (_) => SaveWholeScoreDialog(
        library,
        sheets.isEmpty ? 1 : sheets.length,
        initialName: activeBook == null ? textName : '${activeBook!.name} · 整谱',
        initialPath: activeBook?.parent ?? '',
      ),
    );
    if (result == null || !mounted) return;
    setState(() => busy = true);
    try {
      await _persist();
      final snapshot = _snapshot();
      final entry = await library.save(
        snapshot,
        title: result.name,
        destination: result.path,
      );
      final loaded = await library.open(entry.id!);
      if (mounted) {
        _display(loaded.book, loaded.entry, firstPage: 0);
        tell(
          context,
          '已将 ${snapshot.pages.length} 页合为「${entry.name}」，保存到${entry.parent.isEmpty ? '谱库根目录' : entry.parent}',
        );
      }
    } catch (e) {
      if (mounted) {
        tell(context, e is FormatException ? e.message : '保存整谱失败 · $e');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _selectBars(NoteRange value) {
    if (busy || score == null || value == barWindow) return;
    update(() {
      barWindow = value;
      final events = score!.eventsForBars(value);
      selection = events == score!.fullRange ? null : events;
    });
  }

  void _selectRange(NoteRange value) {
    if (barWindow != null && score != null) {
      _selectBars(score!.barsForEvents(value));
      return;
    }
    if (busy || score == null || value == (selection ?? score!.fullRange)) {
      return;
    }
    update(() => selection = value == score!.fullRange ? null : value);
  }

  void showPage(int index, {SourceNote? focus}) {
    _activity++;
    setState(() {
      page = index;
      cursor = focus;
      editorText = sheets[index].text;
      editor.value = TextEditingValue(text: editorText);
      imageStatus = sheets[index].draft.message;
    });
    if (focus != null) focusNote(focus);
  }

  void focusNote(SourceNote note) {
    setState(() => cursor = note);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || cursor != note || !widget.visible) return;
      final end = note.end.clamp(0, editorText.length);
      editor.selection = TextSelection(
        baseOffset: note.start.clamp(0, end),
        extentOffset: end,
      );
      editorFocus.unfocus();
      final card = reviewKey.currentContext;
      if (card != null) {
        Scrollable.ensureVisible(
          card,
          alignment: .06,
          duration: const Duration(milliseconds: 180),
        );
      }
    });
  }

  void nextReview({bool approve = false}) {
    final reviewingSuggestion =
        approve && cursor?.reason == null && cursor?.alternative != null;
    if (approve && cursor != null) {
      final current = cursor!,
          word = editorText.substring(
            current.start.clamp(0, editorText.length),
            current.end.clamp(0, editorText.length),
          );
      if (word.contains('?')) {
        tell(context, '请先把问号改为正确音符，或删去多识别的音');
        return;
      }
      if (word.trim().isNotEmpty) {
        try {
          Score.parse(
            word,
            tonic: page < pageKeys.length ? pageKeys[page] : tonic,
          );
        } on FormatException catch (e) {
          tell(context, e.message);
          return;
        }
      }
      sheet!.approve(current);
      revision++;
      _scheduleSave();
    }
    final items = [
      for (var j = 0; j < sheets.length; j++)
        for (final n in sheets[j].notes) (j, n),
    ];
    final pos = items.indexWhere((r) => identical(r.$2, cursor));
    for (var step = 1; step <= items.length; step++) {
      final item = items[(pos + step) % items.length];
      if (reviewingSuggestion
          ? item.$2.reason == null && item.$2.alternative != null
          : item.$2.reason != null) {
        showPage(item.$1, focus: item.$2);
        return;
      }
    }
    setState(() => cursor = null);
    editorFocus.unfocus();
  }

  void startReview() {
    if (sheets.any((s) => s.pending != 0)) {
      nextReview();
    } else if (sheet!.notes.isNotEmpty) {
      focusNote(sheet!.notes.first);
    }
    if (cursor != null) unawaited(_openScoreEditor());
  }

  void _replaceEvidence(ScoreSheet old, ScoreSheet replacement) {
    for (final p in sheets.where((p) => p != old)) {
      for (final arc in p.arcs.where((a) => a.end.page == old).toList()) {
        final index = arc.end.event;
        int? target;
        if (old.text == replacement.text) {
          target = index;
        } else if (index != null) {
          final box = old.notes
              .where((n) => old.eventAt(n) == index)
              .firstOrNull
              ?.box;
          final anchor = box == null || box.isEmpty
              ? null
              : replacement.notes.where((n) => n.box == box).firstOrNull;
          if (anchor != null) target = replacement.eventAt(anchor);
        }
        p.arcs.remove(arc);
        if (target != null) {
          p.arcs.add(SheetArc(arc.start, replacement.point(target), arc.kind));
        }
      }
    }
    sheets[page] = replacement;
  }

  _ImageRequest _beginImages(_ImageAction action, {String? hint}) {
    final pending = sheets.isEmpty ? _pendingNewBook : null;
    final destination = action == _ImageAction.append
        ? pending?.destination ?? _displayedDestination
        : _ImageDestination();
    if (action == _ImageAction.append &&
        pending == null &&
        activeBook == null) {
      destination.unsaved = _snapshot();
    }
    final job = _ImageRequest(
      action,
      destination,
      _document,
      revision,
      _activity,
      playing || rendering,
      tonic,
      bpm,
      pending?.names.first ?? activeBook?.name ?? textName,
    )..hint = hint;
    setState(() => _imageQueue.addLast(job));
    if (identical(job, _imageQueue.first)) job.turn.complete();
    return job;
  }

  bool _sameDestination(_ImageRequest job) => job.destination.id != null
      ? activeBook?.id == job.destination.id
      : identical(_displayedDestination, job.destination);

  bool _mayPresent(_ImageRequest job) =>
      mounted &&
      widget.visible &&
      !busy &&
      !pickingImages &&
      !playing &&
      !job.wasPlaying &&
      _document == job.session &&
      revision == job.revision &&
      _activity == job.activity &&
      !editorFocus.hasFocus &&
      !speedFocus.hasFocus &&
      ModalRoute.of(context)?.isCurrent == true;

  void _notice(String message, {LibraryEntry? entry, int firstPage = 0}) {
    if (mounted) {
      setState(
        () => _imageNotices.addLast((
          message: message,
          entry: entry,
          firstPage: firstPage,
        )),
      );
    }
  }

  void _endImages(_ImageRequest job) {
    if (!mounted) return;
    final wasFirst = identical(_imageRequest, job);
    setState(() => _imageQueue.remove(job));
    if (wasFirst) _imageRequest?.turn.complete();
  }

  Future<void> _saveBeforeOpening() async {
    if (activeBook != null) {
      await _persist();
    } else if (revision > 0 && editorText.trim().isNotEmpty) {
      await library.save(_snapshot(), title: textName);
    }
  }

  void _showRecognized(LibraryBook loaded, int firstPage) {
    _display(loaded.book, loaded.entry, firstPage: firstPage);
    if (sheets.any((s) => s.pending > 0)) nextReview();
  }

  Future<void> _newBookReady(_ImageRequest job, LibraryEntry entry) async {
    job.destination.id = entry.id;
    if (!mounted) return;
    if (entry.id == activeBook?.id) {
      _notice('「${entry.name}」已在当前谱面打开');
      return;
    }
    if (_mayPresent(job) && (activeBook != null || revision == 0)) {
      await _persist();
      if (!mounted) return;
      final loaded = await library.open(entry.id!);
      if (_mayPresent(job)) {
        _showRecognized(loaded, 0);
        return;
      }
    }
    _notice('「${entry.name}」已在谱库就绪', entry: entry);
  }

  Future<void> _openReady(_ImageNotice notice) async {
    final entry = notice.entry;
    if (busy || entry == null) return;
    _activity++;
    if (activeBook?.id == entry.id && sheets.isNotEmpty) {
      showPage(notice.firstPage.clamp(0, sheets.length - 1));
      setState(() => _imageNotices.remove(notice));
      return;
    }
    setState(() => busy = true);
    try {
      await _saveBeforeOpening();
      if (!mounted) return;
      final loaded = await library.open(entry.id!);
      if (mounted) {
        _imageNotices.remove(notice);
        _showRecognized(loaded, notice.firstPage);
      }
    } catch (e) {
      _imageNotices.remove(notice);
      _notice('打开识谱结果失败 · $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _appendRecognized(_ImageRequest job, ScoreBook incoming) async {
    // A library move, document switch or audio render already in progress finishes
    // first. Editing and playing remain available while the files are committed.
    while (mounted && busy) {
      await _foreground!.future;
    }
    if (!mounted) return;
    final barrier = _appendCommit = Completer<void>();
    try {
      final result = await library.appendImages(
        id: job.destination.id,
        current: _sameDestination(job) ? _snapshot() : job.destination.unsaved,
        incoming: incoming,
        title: job.title,
      );
      final saved = result.saved;
      final start = saved.book.pages.length - incoming.pages.length;
      final sameDestination = _sameDestination(job);
      job.destination.id = saved.entry.id;
      job.destination.unsaved = null;
      if (result.detached || !sameDestination) {
        _notice(
          result.detached
              ? '原谱已移除，识读页已另存为「${saved.entry.name}」'
              : '已将 ${incoming.pages.length} 页追加至「${saved.entry.name}」',
          entry: saved.entry,
          firstPage: start,
        );
        return;
      }
      final navigate = _mayPresent(job);
      if (sheets.isEmpty) sheets.addAll(_snapshot().pages);
      final first = sheets.length;
      final oldScore = score;
      sheets.addAll(saved.book.pages.skip(start));
      activeBook = saved.entry;
      _displayedDestination = job.destination;
      revision++;
      // A final save started from dispose also waits for this merge.
      if (!mounted) return;
      setState(() {
        _parse();
        if (oldScore != null &&
            score != null &&
            selection == null &&
            barWindow == null &&
            unresolvedEvents.any((i) => i >= oldScore.notes.length) &&
            !unresolvedEvents.any((i) => i < oldScore.notes.length)) {
          selection = (start: 0, end: oldScore.notes.length);
        }
        _imageNotices.addLast((
          message: '已追加 ${incoming.pages.length} 页',
          entry: saved.entry,
          firstPage: first,
        ));
      });
      if (navigate) showPage(first);
      _scheduleSave();
    } finally {
      _appendCommit = null;
      barrier.complete();
    }
  }

  Future<void> _readPictures({bool append = false, ScoreSheet? reread}) async {
    if (!_canPickImages) return;
    final store = library,
        reader = widget.readImage,
        canUseCloud = widget.cloudEnabled;
    final job = _beginImages(
      append ? _ImageAction.append : _ImageAction.newBook,
    );
    final picked = <ImportedFile>[];
    try {
      if (reread == null) {
        setState(() => pickingImages = true);
        try {
          picked.addAll(await (widget.pickImages ?? device.pickImages)());
        } finally {
          if (mounted) setState(() => pickingImages = false);
        }
      }
      if (!mounted || (reread == null && picked.isEmpty)) return;
      final sources = reread == null ? picked : [reread.file!];
      // Pin the selected bytes immediately, even when another batch owns the reader.
      await withScoreImages(sources, (files) async {
        if (!mounted) return;
        setState(() => job.names = [for (final file in files) file.name]);
        await job.turn.future;
        if (!mounted) return;
        final origin = append || reread != null
            ? null
            : await ScoreLibrary.imageOrigin(files);
        if (origin != null) {
          final existing = await store.imported(origin);
          if (existing != null) {
            await _newBookReady(job, existing);
            return;
          }
        }
        final pages = <ScoreSheet>[];
        for (final (index, file) in files.indexed) {
          if (!mounted) return;
          setState(() {
            job.startedPages = index + 1;
            job.hint = '正在识别 ${index + 1}/${files.length} · ${file.name}';
          });
          ScoreDraft draft;
          try {
            draft = await reader(file.path);
          } catch (_) {
            if (reread != null) rethrow;
            draft = ScoreDraft(
              '?',
              canUseCloud ? '本地未能读出谱行，可进行云端复核或手动输入。' : '本地未能读出谱行，可手动输入。',
            );
          }
          pages.add(ScoreSheet(file, draft));
        }
        if (!mounted) return;
        setState(() => job.hint = null);
        final newBook = ScoreBook(
          pages,
          tonic: job.tonic,
          bpm: job.bpm,
          legacyDots: false,
        );
        if (append) {
          await _appendRecognized(job, newBook);
        } else {
          final entry = await store.save(
            newBook,
            title: reread == null ? files.first.name : '${reread.name} · 重新识读',
            origin: origin,
          );
          await _newBookReady(job, entry);
        }
      });
    } catch (e) {
      await job.turn.future;
      final name = reread?.name ?? picked.firstOrNull?.name;
      _notice(
        '识读谱图失败${name == null ? '' : ' · $name'} · ${e is FormatException ? e.message : e}',
      );
    } finally {
      try {
        for (final file in picked) {
          try {
            await file.release();
          } on FileSystemException catch (e) {
            debugPrint('清理导入的临时谱图失败 · $e');
          }
        }
      } finally {
        _endImages(job);
      }
    }
  }

  void _applyReview() {
    final result = _reviewResult, current = sheet;
    if (result == null || result.page != current || current == null || busy) {
      return;
    }
    try {
      result.check();
      update(() {
        final next = current.withCloud(result.draft);
        previousCloud.remove(current);
        previousCloud[next] = current;
        _replaceEvidence(current, next);
        _reviewResult = null;
        cursor = null;
        editorText = next.text;
        editor.text = editorText;
        imageStatus = result.draft.message;
        _parse();
      });
      if (sheet!.pending > 0) nextReview();
    } on FormatException catch (e) {
      setState(() => _reviewResult = null);
      _notice(e.message);
    }
  }

  Future<void> cloudPage() async {
    final current = sheet;
    if (!_canReview || current?.file == null || !widget.cloudEnabled) return;
    final service = widget.provider;
    final job = _beginImages(
      _ImageAction.review,
      hint: '${service.label} 正在复核 · ${current!.file!.name}',
    );
    final fallback = page > 0 ? sheets[page - 1].draft.tonic : null;
    try {
      final access = PracticeSettings.instance.reviewAccess(service);
      final result = await withScoreImages(
        [current.file!],
        (files) => readCloudScore(
          files.single.path,
          apiKey: access.key,
          permit: access.permit,
          provider: service,
          local: current.localDraft.noteBounds.isEmpty
              ? null
              : current.localDraft,
          fallbackTonic: fallback,
        ),
      );
      access.permit.check();
      if (!mounted || !sheets.contains(current)) return;
      setState(
        () => _reviewResult = (
          page: current,
          draft: result,
          check: access.permit.check,
        ),
      );
      if (_mayPresent(job) && sheet == current) _applyReview();
    } catch (e) {
      if (mounted && sheets.contains(current)) {
        _notice('复核失败 · ${e is FormatException ? e.message : e}');
      }
    } finally {
      _endImages(job);
    }
  }

  Future<void> _importText({bool append = false}) async {
    if (busy || pickingImages) return;
    _activity++;
    setState(() => busy = true);
    ImportedFile? file;
    try {
      file = await (widget.pickText?.call() ?? device.pick(2));
      if (file == null || !mounted) return;
      await _persist();
      final text = await File(file.path).readAsString(encoding: utf8);
      final origin = ScoreLibrary.textOrigin(text);
      final existing = append ? null : await library.imported(origin);
      if (existing != null) {
        final loaded = await library.open(existing.id!);
        if (mounted) _display(loaded.book, loaded.entry);
        return;
      }
      if (!mounted) return;
      final start = append ? sheets.length : 0;
      final imported = ScoreBook.decode(text);
      var book =
          imported ??
          ScoreBook(
            [ScoreSheet.fromText(file.name, text)],
            tonic: tonic,
            bpm: bpm,
            legacyDots: false,
          );
      if (append) {
        if (imported != null) {
          book.pages.first.manualTonic ??= book.pages.first.effectiveTonic(
            book.tonic,
          );
        }
        for (final p in book.pages) {
          if (book.legacyDots != legacyDots) p.dotStyle ??= book.legacyDots;
        }
        book = ScoreBook(
          [...sheets, ...book.pages],
          tonic: tonic,
          bpm: bpm,
          legacyDots: legacyDots,
          display: display,
        );
      }
      final entry = await library.save(
        book,
        title: append ? activeBook?.name ?? textName : file.name,
        id: append ? activeBook?.id : null,
        origin: append ? null : origin,
      );
      final loaded = await library.open(entry.id!);
      if (mounted) _display(loaded.book, loaded.entry, firstPage: start);
    } catch (e) {
      if (mounted) {
        setState(
          () => status = e is FormatException ? e.message : e.toString(),
        );
      }
    } finally {
      try {
        await file?.release();
      } finally {
        if (mounted) setState(() => busy = false);
      }
    }
  }

  Future<void> previewPrint() async {
    _activity++;
    final book = _snapshot();
    final title = (activeBook?.name ?? textName).replaceFirst(
      RegExp(
        r'(?:\.xianpu\.txt|\.(?:jpg|jpeg|png|webp|bmp|txt))$',
        caseSensitive: false,
      ),
      '',
    );
    final source = PrintSource.capture(book, title);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ScorePrintPreview(
          source: source,
          currentPage: page.clamp(0, source.pages.length - 1),
          notation: book.display ?? ScoreDisplay.numbered,
        ),
      ),
    );
  }

  Future<void> exportBook() async {
    if (busy || pickingImages) return;
    setState(() => busy = true);
    try {
      final book = _snapshot();
      final result = await (widget.saveBook ?? device.saveBook)(book.encode());
      if (mounted && result != null) {
        tell(context, '已导出 ${book.pages.length} 页 · $result');
      }
    } catch (e) {
      if (mounted) tell(context, '保存谱本失败 · $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void setSpeed(int value) {
    update(() {
      bpm = value;
      speedInput.text = '$value';
    });
  }

  Future<void> produce(bool save) async {
    if (busy || (save && pickingImages)) return;
    _activity++;
    if (playing && !save) {
      setState(_stop);
      return;
    }
    final entered = int.tryParse(speedInput.text.trim());
    if (entered == null || entered < 20 || entered > 300) {
      setState(() => status = '速度请输入 20–300 之间的整数');
      return;
    }
    if (entered != bpm) setSpeed(entered);
    speedFocus.unfocus();
    final request = ++playRequest;
    setState(() {
      busy = true;
      rendering = !save;
      status = null;
    });
    try {
      final parsed = score;
      if (parsed == null) throw FormatException(notationError ?? '请先输入一段乐谱');
      if (_containsUnknown(selection ?? parsed.fullRange)) {
        throw const FormatException('选段中有未辨认的音符，请先校对问号或缩小选段');
      }
      final output = audio;
      final phrase = parsed.excerpt(
        selection ?? parsed.fullRange,
        bars: barWindow,
      );
      final v = revision, tempo = bpm, voice = timbre;
      if (generatedRevision != v ||
          generated == null ||
          !await generated!.exists()) {
        final bytes = await renderInBackground(
          phrase,
          tempo.toDouble(),
          voice,
          a4: widget.a4,
          voice: parsed.hasMultipleVoices ? scoreVoice : ScoreVoice.both,
        );
        if (!mounted) return;
        final dir = await output.scratch;
        final file = File('${dir.path}/score-$v.wav');
        await file.writeAsBytes(bytes);
        if (!mounted ||
            (!save && (!widget.visible || request != playRequest))) {
          if (generated?.path != file.path && await file.exists()) {
            await file.delete();
          }
          return;
        }
        // Playback can finish one poll before the native decoder releases its WAV.
        _stop(releaseDevice: widget.visible);
        final old = generated;
        if (old != null && old.path != file.path && await old.exists()) {
          await old.delete();
        }
        generated = file;
        generatedRevision = v;
      }
      if (!mounted || (!save && (!widget.visible || request != playRequest))) {
        return;
      }
      if (save) {
        final where = await output.saveWave(generated!.path);
        if (mounted && where != null) setState(() => status = '已导出 $where');
      } else {
        output.play(generated!.path);
        setState(() => playing = true);
        ticker?.cancel();
        ticker = Timer.periodic(const Duration(milliseconds: 140), (t) {
          if (!mounted || !output.playing) {
            t.cancel();
            if (mounted) setState(() => playing = false);
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => status = e is FormatException ? e.message : e.toString(),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          rendering = false;
          busy = false;
        });
      }
    }
  }

  bool _containsUnknown(NoteRange range) =>
      unresolvedEvents.any((i) => i >= range.start && i < range.end);

  @override
  Widget build(BuildContext context) {
    final parsed = score, draft = imageDraft;
    final waitingImages = [
      for (final job in _imageQueue) ...job.names.skip(job.startedPages),
    ];
    final pendingBook = sheets.isEmpty ? _pendingNewBook : null;
    final range = selection ?? parsed?.fullRange;
    final unknown = range != null && _containsUnknown(range);
    final byBar = barWindow;
    final partial =
        parsed != null &&
        (byBar == null
            ? selection != null
            : byBar != (start: 0, end: parsed.measures.length));
    final beats = byBar != null && parsed != null
        ? parsed.measures[byBar.end - 1].toBeat -
              parsed.measures[byBar.start].fromBeat
        : parsed != null && range != null
        ? parsed.notes
              .getRange(range.start, range.end)
              .fold(0.0, (v, n) => v + n.beats)
        : 0.0;
    final current = sheet;
    final tokens = scoreTokens(editorText);
    final linked = <(SourceNote, int)>[];
    var ti = 0;
    if (current != null) {
      for (final n in current.notes) {
        while (ti < tokens.length && tokens[ti].end <= n.start) {
          ti++;
        }
        if (ti < tokens.length && tokens[ti].start < n.end) linked.add((n, ti));
      }
    }
    final aligned = draft != null && linked.isNotEmpty;
    final offset = page < pageOffsets.length ? pageOffsets[page] : 0;
    final hits = [
      for (var i = 0; i < linked.length; i++)
        if (range != null &&
            linked[i].$2 + offset >= range.start &&
            linked[i].$2 + offset < range.end)
          i,
    ];
    final pending = sheets.fold(0, (v, s) => v + s.pending);
    final visibleScore = page < pageScores.length ? pageScores[page] : null;
    String location(SheetPoint p) {
      final i = sheets.indexOf(p.page), event = p.event;
      if (i < 0 || i >= pageScores.length || event == null) return '待核音位';
      final local = pageScores[i];
      if (local == null || event >= local.notes.length) return '待核音位';
      final m = local.notes[event].measure;
      var first = event;
      while (first > 0 && local.notes[first - 1].measure == m) {
        first--;
      }
      final previous = pageScores
          .take(i)
          .whereType<Score>()
          .fold(0, (sum, p) => sum + p.measures.length);
      return '第 ${previous + m} 小节第 ${event - first + 1} 音';
    }

    final pendingEvents = {
      for (final link in linked)
        if (link.$1.reason != null) link.$2,
    };
    void selectOnPage(int index) {
      final source = linked.where((l) => l.$2 == index).firstOrNull;
      if (source != null) focusNote(source.$1);
    }

    void closeReview() {
      setState(() => cursor = null);
      editorFocus.unfocus();
    }

    void replaceReading(String value) {
      final n = cursor;
      if (n == null || busy) return;
      final start = n.start, end = n.end;
      final original = editorText.substring(start, end);
      final event = current?.eventAt(n);
      if (event != null && visibleScore != null) {
        try {
          ScoreEdits(
            current!,
            pageKeys[page],
            legacyDots,
          ).replace(event, value);
          if (n.alternative == value && value != original) {
            n.alternative = original;
          }
          _afterScoreEdit();
          if (current.notes.contains(n)) focusNote(n);
        } on FormatException catch (e) {
          tell(context, e.message);
        }
        return;
      }
      if (n.alternative == value && value != original) n.alternative = original;
      editor.value = TextEditingValue(
        text: editorText.replaceRange(start, end, value),
        selection: TextSelection(
          baseOffset: start,
          extentOffset: start + value.length,
        ),
      );
      // The user explicitly replaced this span. A newly prefixed accidental
      // or a newly inserted note belongs to the selected image anchor.
      n.start = start;
      n.end = start + value.length;
    }

    void nextSource() {
      if (current == null || cursor == null) return;
      final i = current.notes.indexOf(cursor!);
      if (i + 1 < current.notes.length) {
        focusNote(current.notes[i + 1]);
      } else if (page + 1 < sheets.length &&
          sheets[page + 1].notes.isNotEmpty) {
        showPage(page + 1, focus: sheets[page + 1].notes.first);
      }
    }

    final body = NotationScope(
      mode: display,
      child: PageBody(
        children: [
          pageTitle('乐谱练习', '输入乐谱或导入印刷谱面，按自己的速度试听和练习。'),
          const SizedBox(height: 20),
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading(
                  activeBook == null ? '乐谱编辑' : '乐谱编辑 · ${activeBook!.name}',
                  icon: Icons.edit_note_rounded,
                  trailing: _imageRequest == null
                      ? null
                      : const Tooltip(
                          message: '正在后台识谱',
                          child: Icon(
                            Icons.hourglass_top_rounded,
                            size: 17,
                            color: muted,
                          ),
                        ),
                ),
                if (_imageRequest?.hint case final hint?)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        hint,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: muted),
                      ),
                    ),
                  ),
                if (waitingImages.isNotEmpty)
                  ExpansionTile(
                    key: const ValueKey('score-import-queue'),
                    tilePadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('等待导入 ${waitingImages.length} 张'),
                    subtitle: Text(
                      '下一张 · ${waitingImages.first}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          [
                            for (final (index, name) in waitingImages.indexed)
                              '${index + 1}. $name',
                          ].join('\n'),
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 13),
                SegmentedButton<ScoreDisplay>(
                  key: const ValueKey('notation-mode'),
                  segments: const [
                    ButtonSegment(
                      value: ScoreDisplay.numbered,
                      label: Text('简谱'),
                    ),
                    ButtonSegment(
                      value: ScoreDisplay.staff,
                      label: Text('五线谱'),
                    ),
                  ],
                  selected: {display},
                  onSelectionChanged: busy
                      ? null
                      : (v) {
                          setState(() {
                            display = v.single;
                            if (generatedRevision == revision) {
                              generatedRevision++;
                            }
                            revision++;
                          });
                          _scheduleSave();
                        },
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: busy ? null : () => _openScoreEditor(),
                      icon: const Icon(Icons.draw_outlined, size: 18),
                      label: const Text('乐谱修改器'),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy ? null : _browseLibrary,
                      icon: const Icon(Icons.library_music_outlined, size: 18),
                      label: const Text('我的谱库'),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy || pickingImages
                          ? null
                          : () => _importText(),
                      icon: const Icon(Icons.text_snippet_outlined, size: 18),
                      label: const Text('导入文字'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _canPickImages ? () => _readPictures() : null,
                      icon: const Icon(
                        Icons.add_photo_alternate_outlined,
                        size: 18,
                      ),
                      label: const Text('导入谱图'),
                    ),
                    if (sheets.isNotEmpty || pendingBook != null)
                      Tooltip(
                        message:
                            '追加到「${pendingBook?.names.first ?? activeBook?.name ?? textName}」',
                        child: OutlinedButton.icon(
                          onPressed: _canPickImages
                              ? () => _readPictures(append: true)
                              : null,
                          icon: const Icon(Icons.post_add_outlined, size: 18),
                          label: const Text('追加谱页'),
                        ),
                      ),
                    if (sheets.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: busy || pickingImages
                            ? null
                            : () => _importText(append: true),
                        icon: const Icon(Icons.playlist_add, size: 18),
                        label: const Text('追加文字谱'),
                      ),
                    OutlinedButton.icon(
                      onPressed: busy || editorText.trim().isEmpty
                          ? null
                          : _saveWholeScore,
                      icon: const Icon(
                        Icons.create_new_folder_outlined,
                        size: 18,
                      ),
                      label: const Text('合为整谱入库'),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          busy ||
                              pickingImages ||
                              (sheets.isEmpty && editorText.trim().isEmpty)
                          ? null
                          : exportBook,
                      icon: const Icon(Icons.menu_book_outlined, size: 18),
                      label: const Text('导出整本乐谱'),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          busy ||
                              pickingImages ||
                              (sheets.isEmpty && editorText.trim().isEmpty)
                          ? null
                          : previewPrint,
                      icon: const Icon(Icons.print_outlined, size: 18),
                      label: const Text('导出图片 / PDF'),
                    ),
                  ],
                ),
                if (_imageNotices.firstOrNull case final notice?)
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(notice.message),
                      if (notice.entry != null)
                        TextButton(
                          onPressed: busy ? null : () => _openReady(notice),
                          child: Text(
                            notice.entry!.id == activeBook?.id
                                ? '查看新页'
                                : '打开识别结果',
                          ),
                        ),
                      if (_imageNotices.length > 1)
                        Text('另有 ${_imageNotices.length - 1} 条结果'),
                      IconButton(
                        tooltip: '关闭此提示',
                        onPressed: () =>
                            setState(() => _imageNotices.remove(notice)),
                        icon: const Icon(Icons.close, size: 16),
                      ),
                    ],
                  ),
                if (current != null) ...[
                  const SizedBox(height: 9),
                  Wrap(
                    spacing: 7,
                    runSpacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      DropdownButton<int>(
                        value: page,
                        items: [
                          for (var i = 0; i < sheets.length; i++)
                            DropdownMenuItem(
                              value: i,
                              child: Text('第 ${i + 1} / ${sheets.length} 页'),
                            ),
                        ],
                        onChanged: busy
                            ? null
                            : (n) {
                                if (n != null) showPage(n);
                              },
                      ),
                      if (widget.cloudEnabled &&
                          picture != null &&
                          current.staff == null)
                        OutlinedButton.icon(
                          onPressed: _canReview ? cloudPage : null,
                          icon: const Icon(Icons.cloud_outlined, size: 17),
                          label: Text('${widget.provider.label} 复核本页'),
                        ),
                      if (_reviewResult?.page == current && widget.cloudEnabled)
                        TextButton(
                          onPressed: busy ? null : _applyReview,
                          child: const Text('应用本页复核'),
                        ),
                      if (previousCloud.containsKey(current))
                        TextButton(
                          onPressed: busy
                              ? null
                              : () {
                                  update(() {
                                    _replaceEvidence(
                                      current,
                                      previousCloud.remove(current)!,
                                    );
                                    cursor = null;
                                    editorText = sheet!.text;
                                    editor.text = editorText;
                                    imageStatus = sheet!.draft.message;
                                    _parse();
                                  });
                                },
                          child: const Text('撤销本页云端复核'),
                        ),
                      PopupMenuButton<String>(
                        tooltip: '管理谱页',
                        enabled: !busy,
                        onSelected: (v) {
                          if (v == '从原图识读为新谱本') {
                            unawaited(_readPictures(reread: current));
                            return;
                          }
                          update(() {
                            final old = sheets.removeAt(page);
                            if (v == '前移') {
                              page--;
                              sheets.insert(page, old);
                            }
                            if (v == '后移') {
                              page++;
                              sheets.insert(page, old);
                            }
                            if (v == '移除此页') {
                              if (_reviewResult?.page == old) {
                                _reviewResult = null;
                              }
                              previousCloud.remove(old);
                              unawaited(old.file?.release());
                              page = math.max(
                                0,
                                math.min(page, sheets.length - 1),
                              );
                            }
                            cursor = null;
                            selection = null;
                            barWindow = null;
                            editorText = sheet?.text ?? '';
                            editor.text = editorText;
                            imageStatus = sheet?.draft.message;
                            _parse();
                          });
                        },
                        itemBuilder: (_) => [
                          for (final v in [
                            if (current.file != null) '从原图识读为新谱本',
                            if (page > 0) '前移',
                            if (page < sheets.length - 1) '后移',
                            '移除此页',
                          ])
                            PopupMenuItem(
                              value: v,
                              enabled: v != '从原图识读为新谱本' || _canPickImages,
                              child: Text(v),
                            ),
                        ],
                      ),
                    ],
                  ),
                  Text(
                    '${current.name}${page < pageKeys.length ? '  ·  1 = ${noteName(pageKeys[page])}' : ''}',
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
                  const SizedBox(height: 9),
                  if (current.arcs.isNotEmpty || current.rests.isNotEmpty)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      key: PageStorageKey('printed-marks-$page'),
                      title: Text(
                        '谱面记号 · ${current.arcs.length} 条连线 · ${current.rests.length} 组多小节休止',
                        style: const TextStyle(fontSize: 13, color: sea),
                      ),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final r in current.rests)
                          Text(
                            '连续休止 ${(r.end.event ?? 0) - (r.start.event ?? 0) + 1} 小节，从${location(r.start)}开始',
                          ),
                        for (final a in current.arcs)
                          Text(
                            '${a.kind == ArcKind.tie ? '延音线' : '连弓线'}　${location(a.start)} 至 ${location(a.end)}',
                          ),
                        const SizedBox(height: 8),
                      ],
                    ),
                  if (cursor != null)
                    ScoreReviewPanel(
                      key: reviewKey,
                      sheet: current,
                      score: visibleScore,
                      selected: cursor!,
                      pending: pendingEvents,
                      pageNumber: page + 1,
                      pageCount: sheets.length,
                      enabled: !busy,
                      onSelect: selectOnPage,
                      onOpenEditor: () => _openScoreEditor(),
                      onPitchDrag: (event, steps) {
                        try {
                          ScoreEdits(
                            current,
                            pageKeys[page],
                            legacyDots,
                          ).pitch(event, steps: steps);
                          _afterScoreEdit();
                        } on FormatException catch (e) {
                          tell(context, e.message);
                        }
                      },
                      onAccidental: (event) => _openScoreEditor(event),
                      onChange: replaceReading,
                      onConfirm: () => nextReview(approve: true),
                      onSkip: pending > (cursor!.reason == null ? 0 : 1)
                          ? nextReview
                          : null,
                      onNextNote:
                          current.notes.indexOf(cursor!) + 1 <
                                  current.notes.length ||
                              page + 1 < sheets.length
                          ? nextSource
                          : null,
                      onClose: closeReview,
                    )
                  else if (current.notes.isNotEmpty)
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '全谱待核 $pending 处',
                          style: const TextStyle(
                            color: sea,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (current.notes.any(
                          (n) => n.reason == null && n.alternative != null,
                        ))
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => focusNote(
                                    current.notes.firstWhere(
                                      (n) =>
                                          n.reason == null &&
                                          n.alternative != null,
                                    ),
                                  ),
                            child: Text(
                              '查看单次建议（${current.notes.where((n) => n.reason == null && n.alternative != null).length}）',
                            ),
                          ),
                        TextButton.icon(
                          onPressed: busy ? null : startReview,
                          icon: const Icon(Icons.fact_check_outlined, size: 17),
                          label: Text(pending > 0 ? '校对待核音' : '逐音浏览'),
                        ),
                      ],
                    ),
                ],
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, box) {
                    final input = TextField(
                      key: const ValueKey('score-editor'),
                      controller: editor,
                      focusNode: editorFocus,
                      minLines: picture == null ? 2 : 4,
                      maxLines: 9,
                      enabled: !busy,
                      style: mono(17).copyWith(height: 1.65),
                      decoration: const InputDecoration(
                        hintText: '1 2 3 5 | 6 5 3 -',
                        labelText: '简谱或音名',
                        alignLabelWithHint: true,
                      ),
                    );
                    if (picture == null) {
                      final local = current == null ? parsed : visibleScore;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (local != null)
                            JianpuEditor(
                              score: local,
                              controller: editor,
                              range: selection == null
                                  ? null
                                  : (
                                      start: (selection!.start - offset).clamp(
                                        0,
                                        local.notes.length,
                                      ),
                                      end: (selection!.end - offset).clamp(
                                        0,
                                        local.notes.length,
                                      ),
                                    ),
                              pendingEvents: pendingEvents,
                              onNoteSelected: current?.notes.isNotEmpty == true
                                  ? (m) => selectOnPage(m.event)
                                  : null,
                              onRange: (r) => _selectRange((
                                start: r.start + offset,
                                end: r.end + offset,
                              )),
                              onEdit: () => _openScoreEditor(),
                              enabled: !busy,
                            )
                          else if (editorText.trim().isNotEmpty)
                            Text(
                              notationError ?? '请检查谱面输入',
                              style: const TextStyle(color: accent),
                            ),
                          const SizedBox(height: 12),
                          input,
                        ],
                      );
                    }
                    final original = Image.file(
                      File(picture!.path),
                      fit: BoxFit.contain,
                      errorBuilder: (_, e, stack) =>
                          const Center(child: Text('无法预览原图')),
                    );
                    final preview = Container(
                      height: 160,
                      color: paper,
                      padding: const EdgeInsets.all(6),
                      child: aligned
                          ? ScoreImageSelection(
                              draft: ScoreDraft('', '', [
                                for (final x in linked) x.$1.box,
                              ], draft.aspectRatio),
                              range: hits.isEmpty
                                  ? (start: 0, end: 0)
                                  : (start: hits.first, end: hits.last + 1),
                              onInspect: busy
                                  ? null
                                  : (i) => focusNote(linked[i].$1),
                              reviewIndex: linked.indexWhere(
                                (x) => identical(x.$1, cursor),
                              ),
                              onChanged: busy || range == null
                                  ? null
                                  : (r) => _selectRange((
                                      start: offset + linked[r.start].$2,
                                      end: offset + linked[r.end - 1].$2 + 1,
                                    )),
                              child: original,
                            )
                          : original,
                    );
                    final fullScore = visibleScore == null
                        ? null
                        : JianpuEditor(
                            score: visibleScore,
                            controller: editor,
                            range: range == null || selection == null
                                ? null
                                : (
                                    start: (range.start - offset).clamp(
                                      0,
                                      visibleScore.notes.length,
                                    ),
                                    end: (range.end - offset).clamp(
                                      0,
                                      visibleScore.notes.length,
                                    ),
                                  ),
                            onRange: (r) => _selectRange((
                              start: offset + r.start,
                              end: offset + r.end,
                            )),
                            onEdit: () => _openScoreEditor(),
                            onNoteSelected: (m) {
                              selectOnPage(m.event);
                              unawaited(_openScoreEditor(m.event));
                            },
                            pendingEvents: pendingEvents,
                            enabled: !busy,
                          );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (fullScore != null && cursor == null) fullScore,
                        if (fullScore != null && cursor != null)
                          ExpansionTile(
                            key: PageStorageKey('page-staff-$page'),
                            title: Text(
                              display == ScoreDisplay.staff
                                  ? '本页完整五线谱'
                                  : '本页完整简谱',
                            ),
                            tilePadding: EdgeInsets.zero,
                            children: [fullScore],
                          ),
                        ExpansionTile(
                          title: const Text('整页原图与选段'),
                          tilePadding: EdgeInsets.zero,
                          children: [preview],
                        ),
                        ExpansionTile(
                          controller: sourcePanel,
                          title: const Text('整页文字'),
                          tilePadding: EdgeInsets.zero,
                          children: [input],
                        ),
                      ],
                    );
                  },
                ),
                if (imageStatus?.isNotEmpty == true) ...[
                  const SizedBox(height: 8),
                  Text(
                    aligned && picture != null
                        ? '${imageStatus!} 在原图上拖过音符即可选段。'
                        : imageStatus!,
                    style: const TextStyle(color: accent, fontSize: 13),
                  ),
                ],
                const SizedBox(height: 6),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 8),
                  visualDensity: VisualDensity.compact,
                  shape: const Border(),
                  title: const Text(
                    '记谱写法与图片范围',
                    style: TextStyle(fontSize: 13, color: muted),
                  ),
                  children: const [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        "5_ 八分音符（半拍），5__ 十六分音符（四分之一拍）。也可粘贴带反斜杠的 \\_。\n"
                        "{2 3}5 在 5 前奏两个倚音，5>{6} 在 5 后奏一个倚音。花括号内可用升降号和八度点。\n"
                        "5~tr 颤音，5~mord 上波音，5~lower 下波音，5~turn 回音。可直接写 5~颤音。时值写在主音后，如 5_~tr。\n"
                        "5. 高八度，5.. 高两组，5, 低八度。#4 / ♯4 升半音，b7 / ♭7 降半音。变音写在每个受影响的音前。\n"
                        "5· 或 5:1.5 表示附点四分音符。0 休止，- 延长一拍，| 分小节。也可写 1=D、D4、F#4、A4:1/2。\n"
                        "可一次选择多张谱图。长按原图上的音符打开校对，拖动选段。下一页默认沿用上一页调号。",
                        style: TextStyle(
                          fontSize: 13,
                          color: muted,
                          height: 1.6,
                        ),
                      ),
                    ),
                  ],
                ),
                if (picture == null && editorText.contains('.'))
                  CheckboxListTile(
                    value: legacyDots,
                    onChanged: busy
                        ? null
                        : (v) => update(() {
                            legacyDots = v ?? false;
                            _parse();
                          }),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('兼容旧谱，将句点读作附点时值'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading(
                  '练习选段',
                  icon: Icons.compare_arrows_rounded,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        byBar == null ? '按音符' : '按小节',
                        style: const TextStyle(fontSize: 13, color: muted),
                      ),
                      const SizedBox(width: 4),
                      Semantics(
                        label: '按整小节选段',
                        child: Switch(
                          key: const ValueKey('measure-selection'),
                          value: byBar != null,
                          onChanged: busy || parsed == null
                              ? null
                              : (on) {
                                  if (on) {
                                    _selectBars(
                                      parsed.barsForEvents(
                                        selection ?? parsed.fullRange,
                                      ),
                                    );
                                  } else {
                                    update(() => barWindow = null);
                                  }
                                },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (parsed != null && range != null)
                  ScoreRangePicker(
                    score: parsed,
                    range: range,
                    measureRange: barWindow,
                    onChanged: busy
                        ? null
                        : byBar == null
                        ? _selectRange
                        : _selectBars,
                  )
                else
                  Text(
                    notationError ?? '请先输入一段乐谱',
                    style: const TextStyle(color: accent),
                  ),
                if (unknown)
                  const Text(
                    '选段中有未辨认的音符，请先校对问号或缩小选段。',
                    style: TextStyle(color: accent),
                  ),
                const Divider(height: 28),
                heading('练习速度', icon: Icons.speed_rounded),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 22,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 114,
                      child: TextField(
                        controller: speedInput,
                        focusNode: speedFocus,
                        enabled: !busy,
                        keyboardType: TextInputType.number,
                        style: mono(18),
                        decoration: const InputDecoration(
                          labelText: '速度',
                          suffixText: 'BPM',
                          isDense: true,
                        ),
                        onChanged: (s) {
                          final n = int.tryParse(s);
                          if (n != null && n >= 20 && n <= 300) {
                            update(() => bpm = n);
                          }
                        },
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('简谱 1 = '),
                        DropdownButton<int>(
                          value: current != null && page < pageKeys.length
                              ? 60 + pageKeys[page] % 12
                              : 60 + tonic % 12,
                          items: List.generate(
                            12,
                            (k) => DropdownMenuItem(
                              value: 60 + k,
                              child: Text(noteNames[k]),
                            ),
                          ),
                          onChanged: busy
                              ? null
                              : (v) {
                                  if (v != null) {
                                    update(() {
                                      if (current != null) {
                                        current.manualTonic = v;
                                      } else {
                                        tonic = v;
                                      }
                                      _parse();
                                    });
                                  }
                                },
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('音色  '),
                        DropdownButton<Timbre>(
                          value: timbre,
                          items: const [
                            DropdownMenuItem(
                              value: Timbre.bowed,
                              child: Text('弓弦合成音'),
                            ),
                            DropdownMenuItem(
                              value: Timbre.sine,
                              child: Text('纯音'),
                            ),
                            DropdownMenuItem(
                              value: Timbre.solfege,
                              child: Text('唱谱（唱名）'),
                            ),
                          ],
                          onChanged: busy
                              ? null
                              : (v) {
                                  if (v != null) update(() => timbre = v);
                                },
                        ),
                      ],
                    ),
                    if (parsed?.hasMultipleVoices == true)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('声部  '),
                          DropdownButton<ScoreVoice>(
                            value: scoreVoice,
                            items: const [
                              DropdownMenuItem(
                                value: ScoreVoice.both,
                                child: Text('都唱'),
                              ),
                              DropdownMenuItem(
                                value: ScoreVoice.upper,
                                child: Text('高声部'),
                              ),
                              DropdownMenuItem(
                                value: ScoreVoice.lower,
                                child: Text('低声部'),
                              ),
                            ],
                            onChanged: busy
                                ? null
                                : (v) {
                                    if (v != null) update(() => scoreVoice = v);
                                  },
                          ),
                        ],
                      ),
                  ],
                ),
                Slider(
                  value: bpm.toDouble(),
                  min: 20,
                  max: 300,
                  divisions: 280,
                  label: '$bpm BPM',
                  onChanged: busy ? null : (v) => setSpeed(v.round()),
                ),
                if (parsed != null && range != null)
                  Text(
                    '${partial ? '选段' : '全谱'}  ·  ${byBar == null ? '第 ${range.start + 1}–${range.end} 个音符或休止' : '第 ${byBar.start + 1}–${byBar.end} 小节'}  ·  ${formatBeats(beats)} 拍  ·  ${(beats * 60 / bpm).toStringAsFixed(2)} 秒',
                    style: const TextStyle(color: muted, fontSize: 13),
                  ),
                const SizedBox(height: 15),
                Wrap(
                  spacing: 9,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed:
                          busy || (!playing && (parsed == null || unknown))
                          ? null
                          : () => produce(false),
                      icon: Icon(
                        playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                      ),
                      label: Text(
                        playing
                            ? '停止播放'
                            : timbre == Timbre.solfege
                            ? (partial ? '唱选段' : '唱谱')
                            : !partial
                            ? '播放乐谱'
                            : '播放选段',
                      ),
                    ),
                    if (!playing && timbre != Timbre.solfege)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.record_voice_over_outlined),
                        label: Text(partial ? '唱选段' : '唱谱'),
                        onPressed: busy || parsed == null || unknown
                            ? null
                            : () async {
                                update(() => timbre = Timbre.solfege);
                                await produce(false);
                              },
                      ),
                    OutlinedButton.icon(
                      onPressed:
                          busy || pickingImages || parsed == null || unknown
                          ? null
                          : () => produce(true),
                      icon: const Icon(Icons.file_download_outlined),
                      label: Text(partial ? '导出选段 WAV' : '导出 WAV'),
                    ),
                  ],
                ),
                if (status != null) ...[
                  const SizedBox(height: 9),
                  SelectableText(
                    status!,
                    style: const TextStyle(color: accent),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    return Listener(
      onPointerDown: (_) {
        if (_imageRequest != null) _activity++;
      },
      onPointerSignal: (_) {
        if (_imageRequest != null) _activity++;
      },
      child: body,
    );
  }
}
