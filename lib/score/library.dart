import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../audio/device.dart';
import '../audio/music.dart';
import 'book.dart';
import 'reader.dart';
import 'sheet.dart';

const _suffix = '.xianpu';
String _leaf(String path) => path.split('/').last;
String _join(String parent, String child) =>
    parent.isEmpty ? child : '$parent/$child';
String parentFolder(String path) {
  final cut = path.lastIndexOf('/');
  return cut < 0 ? '' : path.substring(0, cut);
}

class LibraryEntry {
  const LibraryEntry(this.path, {this.id, this.origin, this.lastOpened});
  final String path;
  final String? id, origin;
  final DateTime? lastOpened;
  bool get isFolder => id == null;
  String get parent => parentFolder(path);
  String get name {
    final leaf = _leaf(path);
    return isFolder ? leaf : leaf.substring(0, leaf.length - _suffix.length);
  }
}

typedef LibraryBook = ({LibraryEntry entry, ScoreBook book});

/// A document is a movable directory containing a score and its original images.
/// Only a portable score is passed to external file pickers.
class ScoreLibrary {
  ScoreLibrary({Directory? root})
    : _root = root,
      _queueKey =
          root?.absolute.uri.normalizePath().toString() ?? 'app-score-library';
  static final instance = ScoreLibrary();
  Directory? _root;
  final String _queueKey;
  static final _queues = <String, Future<void>>{};
  static final _random = Random.secure();
  static String _id() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  static final _assetName = RegExp(
    r'^[0-9a-f]{64}\.(?:png|jpg|jpeg|webp|bmp|gif|heic|img)$',
  );

  Future<Directory> _base() async {
    if (_root == null) {
      final app = Platform.isAndroid
          ? (await AudioDevice.channel.invokeMethod<String>('settingsDir'))!
          : '${Platform.environment['APPDATA'] ?? Directory.current.path}/XianZhun';
      _root = Directory('$app/score-library');
    }
    return _root!.create(recursive: true);
  }

  // Serialise rapid UI actions and two desktop windows accessing the same library.
  Future<T> _run<T>(Future<T> Function(Directory root) action) {
    final previous = _queues[_queueKey] ?? Future<void>.value();
    final result = previous.then((_) async {
      final root = await _base();
      final lock = await File('${root.path}/.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        return await action(root);
      } finally {
        await lock.close();
      }
    });
    final tail = result.then<void>((_) {}, onError: (Object _) {});
    _queues[_queueKey] = tail;
    tail.then((_) {
      if (identical(_queues[_queueKey], tail)) _queues.remove(_queueKey);
    });
    return result;
  }

  static String validTitle(String input) => _name(input);
  static String _name(String input) {
    final value = input.trim();
    if (value.isEmpty ||
        value.length > 100 ||
        value.startsWith('.') ||
        value.endsWith('.') ||
        value.toLowerCase().endsWith(_suffix) ||
        RegExp(r'[<>:"/\\|?*\x00-\x1f]').hasMatch(value) ||
        RegExp(
          r'^(?:con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)',
          caseSensitive: false,
        ).hasMatch(value)) {
      throw const FormatException('请输入有效名称，最多 100 个字符，并避开系统保留字符。');
    }
    return value;
  }

  static Future<Directory> _folder(Directory root, String path) async {
    var directory = root;
    if (path.isNotEmpty) {
      for (final part in path.split('/')) {
        if (_name(part) != part) throw const FormatException('文件夹路径无效');
        directory = Directory('${directory.path}/$part');
        if (await FileSystemEntity.type(directory.path, followLinks: false) !=
            FileSystemEntityType.directory) {
          throw const FormatException('找不到此文件夹');
        }
      }
    }
    return directory;
  }

  static Future<List<LibraryEntry>> _list(
    Directory root,
    String path, {
    bool recursive = false,
  }) async {
    final folder = await _folder(root, path);
    final items = <LibraryEntry>[];
    await for (final node in folder.list(followLinks: false)) {
      final leaf = node.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (node is! Directory || leaf.startsWith('.')) continue;
      final relative = _join(path, leaf);
      if (!leaf.endsWith(_suffix)) {
        items.add(LibraryEntry(relative));
        if (recursive) {
          items.addAll(await _list(root, relative, recursive: true));
        }
        continue;
      }
      final info = jsonDecode(
        await File('${node.path}/info.json').readAsString(),
      );
      final modified = await File(
        '${node.path}/score.xianpu.txt',
      ).lastModified();
      items.add(
        LibraryEntry(
          relative,
          id: info['id'] as String,
          origin: info['origin'] as String?,
          lastOpened: modified,
        ),
      );
    }
    items.sort(
      (a, b) => a.isFolder == b.isFolder
          ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
          : a.isFolder
          ? -1
          : 1,
    );
    return items;
  }

  Future<List<LibraryEntry>> children(String folder) =>
      _run((r) => _list(r, folder));
  Future<List<LibraryEntry>> recent() => _run(
    (r) async =>
        (await _list(r, '', recursive: true)).where((e) => !e.isFolder).toList()
          ..sort((a, b) => b.lastOpened!.compareTo(a.lastOpened!)),
  );
  static Future<LibraryEntry?> _find(
    Directory root,
    bool Function(LibraryEntry) test,
  ) async => (await _list(
    root,
    '',
    recursive: true,
  )).where((e) => !e.isFolder && test(e)).firstOrNull;

  static String textOrigin(String text) =>
      'text-${sha256.convert(utf8.encode(text))}';
  static Future<String> imageOrigin(List<ImportedFile> images) async {
    final hashes = <String>[];
    for (final image in images) {
      hashes.add(
        (await sha256.bind(File(image.path).openRead()).single).toString(),
      );
    }
    return 'images-${sha256.convert(utf8.encode(hashes.join('|')))}';
  }

  Future<LibraryEntry?> imported(String origin) =>
      _run((root) => _find(root, (e) => e.origin == origin));
  Future<LibraryEntry?> locate(String id) =>
      _run((root) => _find(root, (e) => e.id == id));

  Future<LibraryBook> open(String id) => _run((root) async {
    final entry = await _existing(root, id);
    final dir = Directory('${root.path}/${entry.path}');
    final file = File('${dir.path}/score.xianpu.txt');
    final book = ScoreBook.decode(
      await file.readAsString(),
      restorePhoto: (name, data) {
        final asset = data['asset'];
        if (asset is! String || !_assetName.hasMatch(asset)) {
          throw const FormatException('谱图文件名无效');
        }
        final source = ImportedFile('${dir.path}/$asset', name);
        final draft = _readDraft(data['draft']);
        return ScoreSheet(
          source,
          draft,
          localDraft: data['local'] == null ? null : _readDraft(data['local']),
        );
      },
    );
    if (book == null) throw const FormatException('无法读取谱库中的乐谱');
    await file.setLastModified(DateTime.now());
    return (entry: entry, book: book);
  });

  static Future<LibraryEntry> _existing(Directory root, String id) async =>
      await _find(root, (e) => e.id == id) ??
      (throw const FormatException('这份乐谱已移除'));

  static Map<String, dynamic> _draft(ScoreDraft d) => {
    'text': d.text,
    'message': d.message,
    'aspect': d.aspectRatio,
    'tonic': d.tonic,
    'checked': d.pixelChecked,
    if (d.staff != null) 'staff': d.staff!.toJson(),
    'bounds': [
      for (final b in d.noteBounds) [b.left, b.top, b.right, b.bottom],
    ],
    'review': {for (final e in d.review.entries) e.key.toString(): e.value},
    'alternatives': {
      for (final e in d.alternatives.entries) e.key.toString(): e.value,
    },
    'arcs': [
      for (final a in d.arcs) [a.first, a.last, a.kind.name],
    ],
    'rests': [
      for (final r in d.rests) [r.first, r.count],
    ],
  };
  static ScoreDraft _readDraft(dynamic d) {
    Map<int, String> flags(Map values) => {
      for (final e in values.entries) int.parse(e.key): e.value as String,
    };
    return ScoreDraft(
      d['text'],
      d['message'],
      [for (final b in d['bounds']) rectFromList(b)],
      (d['aspect'] as num).toDouble(),
      flags(d['review']),
      d['tonic'],
      flags(d['alternatives']),
      d['checked'],
      [
        for (final a in d['arcs'])
          ScoreArc(a[0], a[1], ArcKind.values.byName(a[2])),
      ],
      [for (final r in d['rests']) RestRun(r[0], r[1])],
      d['staff'] == null ? null : StaffSignature.fromJson(d['staff']),
    );
  }

  /// An import with identical content reuses the user's existing, possibly edited copy.
  Future<LibraryEntry> save(
    ScoreBook book, {
    required String title,
    String? id,
    String? origin,
    String? destination,
  }) => _run((root) async {
    if (id == null && origin != null) {
      final duplicate = await _find(root, (e) => e.origin == origin);
      if (duplicate != null) return duplicate;
    }
    final previous = id == null ? null : await _existing(root, id);
    final docId = previous?.id ?? _id();
    var path = previous?.path ?? '';
    if (previous == null) {
      if (destination != null) {
        await _folder(root, destination);
        final valid = _name(title);
        await _available(root, destination, valid);
        path = _join(destination, '$valid$_suffix');
      } else {
        var base = title
            .replaceFirst(RegExp(r'(?:\.xianpu)?\.[^.]+$'), '')
            .trim()
            .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ');
        if (base.length > 80) base = base.substring(0, 80);
        try {
          base = _name(base);
        } on FormatException {
          base = '未命名乐谱';
        }
        final taken = (await _list(
          root,
          '',
        )).map((e) => e.name.toLowerCase()).toSet();
        var name = base;
        for (var i = 2; taken.contains(name.toLowerCase()); i++) {
          name = '$base ($i)';
        }
        path = '$name$_suffix';
      }
    }
    final target = Directory('${root.path}/$path');
    final dir = previous == null
        ? Directory('${root.path}/.import-$docId')
        : target;
    if (previous == null) await dir.create();
    final temp = File('${dir.path}/.write-${_id()}');
    final newAssets = <File>[];
    var committed = false;
    try {
      final photos = <ScoreSheet, Map<String, dynamic>>{};
      for (final page in book.pages) {
        final file = page.file;
        if (file == null) continue;
        final src = File(file.path);
        final oldAsset = src.uri.pathSegments.last;
        late final String asset;
        if (_assetName.hasMatch(oldAsset) &&
            src.parent.absolute.uri == dir.absolute.uri) {
          asset = oldAsset;
        } else {
          final ext = file.name.split('.').last.toLowerCase();
          final digest = await sha256.bind(src.openRead()).single;
          asset =
              '$digest.${['png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif', 'heic'].contains(ext) ? ext : 'img'}';
          final dst = File('${dir.path}/$asset');
          if (!await dst.exists()) {
            newAssets.add(dst);
            await src.copy(dst.path);
          }
        }
        photos[page] = {
          'asset': asset,
          'draft': _draft(page.draft),
          if (!identical(page.draft, page.localDraft))
            'local': _draft(page.localDraft),
        };
      }
      await temp.writeAsString(book.encode(photos: photos), flush: true);
      await temp.rename('${dir.path}/score.xianpu.txt');
      committed = true;
      if (previous == null) {
        await File('${dir.path}/info.json').writeAsString(
          jsonEncode({'id': docId, 'origin': origin}),
          flush: true,
        );
        await dir.rename(target.path);
      } else {
        final used = photos.values.map((p) => p['asset']).toSet();
        await for (final node in dir.list(followLinks: false)) {
          final name = node.uri.pathSegments.last;
          if (node is File &&
              _assetName.hasMatch(name) &&
              !used.contains(name)) {
            await node.delete();
          }
        }
      }
      return LibraryEntry(
        path,
        id: docId,
        origin: previous?.origin ?? origin,
        lastOpened: DateTime.now(),
      );
    } finally {
      if (await temp.exists()) await temp.delete();
      if (previous == null && await dir.exists()) {
        await dir.delete(recursive: true);
      }
      if (!committed && previous != null) {
        for (final f in newAssets) {
          if (await f.exists()) await f.delete();
        }
      }
    }
  });

  static Future<void> _available(
    Directory root,
    String parent,
    String name, {
    String? except,
  }) async {
    final items = await _list(root, parent);
    if (items.any(
      (e) => e.path != except && e.name.toLowerCase() == name.toLowerCase(),
    )) {
      throw const FormatException('此位置已有同名乐谱或文件夹');
    }
  }

  Future<void> createFolder(String parent, String name) => _run((root) async {
    final dir = await _folder(root, parent);
    final valid = _name(name);
    await _available(root, parent, valid);
    await Directory('${dir.path}/$valid').create();
  });

  Future<LibraryEntry> relocate(
    LibraryEntry entry,
    String destination, {
    String? newName,
  }) => _run((root) async {
    final current = entry.isFolder ? entry : await _existing(root, entry.id!);
    final valid = _name(newName ?? current.name);
    final srcParent = await _folder(root, current.parent);
    final src = current.isFolder
        ? await _folder(root, current.path)
        : Directory('${srcParent.path}/${_leaf(current.path)}');
    final dest = await _folder(root, destination);
    final from = current.path.toLowerCase(), to = destination.toLowerCase();
    if (current.isFolder && (from == to || to.startsWith('$from/'))) {
      throw const FormatException('文件夹不能移入自身或下级文件夹');
    }
    await _available(root, destination, valid, except: current.path);
    final leaf = current.isFolder ? valid : '$valid$_suffix';
    final path = _join(destination, leaf);
    if (path != current.path) await src.rename('${dest.path}/$leaf');
    return LibraryEntry(
      path,
      id: current.id,
      origin: current.origin,
      lastOpened: current.lastOpened,
    );
  });

  Future<void> remove(LibraryEntry entry) => _run((root) async {
    if (entry.isFolder) {
      if (entry.path.isEmpty) throw const FormatException('请选择一个文件夹');
      final dir = await _folder(root, entry.path);
      if (!await dir.list(followLinks: false).isEmpty) {
        throw const FormatException('请先移出文件夹中的乐谱和子文件夹');
      }
      await dir.delete();
    } else {
      final current = await _existing(root, entry.id!);
      await Directory('${root.path}/${current.path}').delete(recursive: true);
    }
  });
}
