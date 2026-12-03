import 'package:flutter/material.dart';
import '../score/library.dart';
import 'style.dart';

class ScoreLibraryPage extends StatefulWidget {
  const ScoreLibraryPage(this.library, {super.key});
  final ScoreLibrary library;
  @override
  State<ScoreLibraryPage> createState() => _ScoreLibraryPageState();
}

class _ScoreLibraryPageState extends State<ScoreLibraryPage> {
  bool recent = true, working = false;
  String path = '';
  late Future<List<LibraryEntry>> items = widget.library.recent();

  void show({bool? history, String? folder}) {
    setState(() {
      recent = history ?? recent;
      path = folder ?? path;
      items = recent ? widget.library.recent() : widget.library.children(path);
    });
  }

  Future<String?> nameDialog(String title, [String initial = '']) async {
    var name = initial;
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          maxLength: 100,
          decoration: const InputDecoration(labelText: '名称'),
          onChanged: (v) => name = v,
          onFieldSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, name),
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Future<void> act(String action, [LibraryEntry? item]) async {
    if (working) return;
    setState(() => working = true);
    try {
      if (action == '新建文件夹' || action == '重命名') {
        final name = await nameDialog(action, item?.name ?? '');
        if (name == null) return;
        if (item == null) {
          await widget.library.createFolder(path, name);
        } else {
          await widget.library.relocate(item, item.parent, newName: name);
        }
      } else if (item != null && action == '移动') {
        final destination = await showDialog<String>(
          context: context,
          builder: (_) => LibraryFolderDialog(widget.library, item: item),
        );
        if (destination == null) return;
        await widget.library.relocate(item, destination);
      } else if (item != null && action == '删除') {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('删除「${item.name}」？'),
            content: Text(
              item.isFolder ? '可以删除空文件夹。' : '将从谱库和历史记录中删除这份副本及其谱图。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('删除'),
              ),
            ],
          ),
        );
        if (ok != true) return;
        await widget.library.remove(item);
      }
      if (mounted) show();
    } catch (e) {
      if (mounted) {
        tell(context, e is FormatException ? e.message : '操作失败 · $e');
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  String details(LibraryEntry entry) {
    if (entry.isFolder) return '文件夹';
    final time = entry.lastOpened!.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${entry.parent.isEmpty ? '谱库根目录' : entry.parent.replaceAll('/', ' / ')}　'
        '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('我的谱库')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: true,
                      icon: Icon(Icons.history),
                      label: Text('导入历史'),
                    ),
                    ButtonSegment(
                      value: false,
                      icon: Icon(Icons.folder_outlined),
                      label: Text('文件夹'),
                    ),
                  ],
                  selected: {recent},
                  onSelectionChanged: working
                      ? null
                      : (v) => show(history: v.single),
                ),
                const SizedBox(height: 12),
                if (!recent)
                  Row(
                    children: [
                      if (path.isNotEmpty)
                        IconButton(
                          tooltip: '上一级',
                          icon: const Icon(Icons.arrow_upward),
                          onPressed: working
                              ? null
                              : () => show(folder: parentFolder(path)),
                        ),
                      Expanded(
                        child: Text(
                          path.isEmpty ? '谱库根目录' : path.replaceAll('/', ' / '),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      IconButton(
                        tooltip: '新建文件夹',
                        icon: const Icon(Icons.create_new_folder_outlined),
                        onPressed: working ? null : () => act('新建文件夹'),
                      ),
                    ],
                  ),
                Expanded(
                  child: FutureBuilder<List<LibraryEntry>>(
                    future: items,
                    builder: (ctx, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        return Center(
                          child: Text('读取谱库失败 · ${snapshot.error}'),
                        );
                      }
                      final entries = snapshot.requireData;
                      if (entries.isEmpty) {
                        return Center(
                          child: Text(recent ? '导入第一份乐谱后，就能在这里点按载入。' : '文件夹为空'),
                        );
                      }
                      return ListView.separated(
                        itemCount: entries.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final entry = entries[i];
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                            ),
                            leading: Icon(
                              entry.isFolder
                                  ? Icons.folder_outlined
                                  : Icons.library_music_outlined,
                              color: sea,
                            ),
                            title: Text(entry.name),
                            subtitle: Text(details(entry)),
                            onTap: working
                                ? null
                                : () {
                                    if (entry.isFolder) {
                                      show(folder: entry.path);
                                    } else {
                                      Navigator.pop(context, entry);
                                    }
                                  },
                            trailing: PopupMenuButton<String>(
                              tooltip: '管理${entry.name}',
                              enabled: !working,
                              onSelected: (v) => act(v, entry),
                              itemBuilder: (_) => [
                                for (final a in ['移动', '重命名', '删除'])
                                  PopupMenuItem(value: a, child: Text(a)),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class LibraryFolderDialog extends StatefulWidget {
  const LibraryFolderDialog(
    this.library, {
    super.key,
    this.item,
    this.initial = '',
  });
  final ScoreLibrary library;
  final LibraryEntry? item;
  final String initial;
  @override
  State<LibraryFolderDialog> createState() => _MoveDialogState();
}

class SaveWholeScoreDialog extends StatefulWidget {
  const SaveWholeScoreDialog(
    this.library,
    this.pageCount, {
    super.key,
    required this.initialName,
    required this.initialPath,
  });
  final ScoreLibrary library;
  final int pageCount;
  final String initialName, initialPath;
  @override
  State<SaveWholeScoreDialog> createState() => _SaveWholeScoreDialogState();
}

class _SaveWholeScoreDialogState extends State<SaveWholeScoreDialog> {
  late String name = widget.initialName, path = widget.initialPath;
  String? error;
  Future<void> finish() async {
    try {
      final valid = ScoreLibrary.validTitle(name);
      final entries = await widget.library.children(path);
      if (entries.any((e) => e.name.toLowerCase() == valid.toLowerCase())) {
        throw const FormatException('此文件夹已有同名乐谱或文件夹，请更换名称');
      }
      if (mounted) Navigator.pop(context, (name: valid, path: path));
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (e) {
      if (mounted) setState(() => error = '读取文件夹失败 · $e');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('合为整谱入库'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('按当前顺序将 ${widget.pageCount} 页保存为一份可连续演奏和编辑的乐谱。'),
          const SizedBox(height: 14),
          TextFormField(
            initialValue: name,
            autofocus: true,
            maxLength: 100,
            decoration: InputDecoration(labelText: '整谱名称', errorText: error),
            onChanged: (v) {
              name = v;
              if (error != null) setState(() => error = null);
            },
            onFieldSubmitted: (_) => finish(),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.folder_outlined),
            title: Text(path.isEmpty ? '谱库根目录' : path.replaceAll('/', ' / ')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final dest = await showDialog<String>(
                context: context,
                builder: (_) =>
                    LibraryFolderDialog(widget.library, initial: path),
              );
              if (mounted && dest != null) {
                setState(() {
                  path = dest;
                  error = null;
                });
              }
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: finish, child: const Text('保存整谱')),
    ],
  );
}

class _MoveDialogState extends State<LibraryFolderDialog> {
  late String path = widget.initial;
  late Future<List<LibraryEntry>> items = widget.library.children(path);
  void navigate(String next) => setState(() {
    path = next;
    items = widget.library.children(next);
  });
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.item == null ? '选择谱库位置' : '移动「${widget.item!.name}」'),
    content: SizedBox(
      width: 380,
      height: 270,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: IconButton(
              tooltip: '上一级',
              icon: const Icon(Icons.arrow_upward),
              onPressed: path.isEmpty
                  ? null
                  : () => navigate(parentFolder(path)),
            ),
            title: Text(path.isEmpty ? '谱库根目录' : path.replaceAll('/', ' / ')),
          ),
          Expanded(
            child: FutureBuilder<List<LibraryEntry>>(
              future: items,
              builder: (_, s) {
                if (s.hasError) return Text('读取失败 · ${s.error}');
                if (s.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final dirs = s.requireData
                    .where((e) => e.isFolder && e.path != widget.item?.path)
                    .toList();
                if (dirs.isEmpty) return const Center(child: Text('没有下级文件夹'));
                return ListView(
                  children: [
                    for (final d in dirs)
                      ListTile(
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(d.name),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => navigate(d.path),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: path == widget.item?.parent
            ? null
            : () => Navigator.pop(context, path),
        child: Text(widget.item == null ? '选用此文件夹' : '移到这里'),
      ),
    ],
  );
}
