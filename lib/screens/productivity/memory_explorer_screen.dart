import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/local_index_service.dart';
import '../../services/user_profile_service.dart';

class MemoryExplorerScreen extends StatefulWidget {
  const MemoryExplorerScreen({super.key});

  @override
  State<MemoryExplorerScreen> createState() => _MemoryExplorerScreenState();
}

class _MemoryExplorerScreenState extends State<MemoryExplorerScreen> {
  static const _channel = MethodChannel('com.mokshith.jarvis/accessibility');
  final _index = LocalIndexService.instance;
  final _query = TextEditingController();
  String _filter = 'All';
  List<Map<String, dynamic>> _items = [];
  Map<String, dynamic> _stats = {};
  bool _loading = true;
  bool _importing = false;

  static const _filters = ['All', 'Chats', 'Facts', 'Notes', 'Notifications', 'Docs'];
  static const _sourceMap = {
    'Chats': 'conversation',
    'Facts': 'fact',
    'Notes': 'note',
    'Notifications': 'notification',
    'Docs': 'document',
  };

  String? get _sourceFilter => _sourceMap[_filter];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final stats = await _index.getStats();
    final query = _query.text.trim();
    final items = query.isEmpty
        ? await _index.listRecent(limit: 60, sourceFilter: _sourceFilter)
        : await _index.search(query, limit: 60, sourceFilter: _sourceFilter);
    if (!mounted) return;
    setState(() {
      _stats = stats;
      _items = items;
      _loading = false;
    });
  }

  Future<void> _importDocument() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final selected = await _channel.invokeMapMethod<String, dynamic>(
        'pickMemoryTextDocument',
      );
      final content = selected?['content']?.toString() ?? '';
      if (content.trim().isEmpty) {
        throw PlatformException(code: 'EMPTY_DOCUMENT', message: 'The selected document contains no readable text.');
      }
      await _index.indexDocument(
        source: 'document',
        packageName: 'imported',
        title: selected?['name']?.toString() ?? 'Imported document',
        sourceUri: selected?['uri']?.toString() ?? '',
        importance: 4,
        content: content,
      );
      await UserProfileService.instance.logFeatureUsed('memory_document_import');
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Document added to local memory.')));
      }
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message ?? 'Document import failed.')),
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _delete(Map<String, dynamic> item) async {
    final id = (item['id'] as num?)?.toInt();
    if (id == null) return;
    await _index.deleteById(id);
    await _refresh();
  }

  Future<void> _clearAll() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear local memory index?'),
        content: const Text('This deletes indexed chats, facts, notes, notifications and documents from this device. It does not delete your original files.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear all')),
        ],
      ),
    );
    if (confirm == true) {
      await _index.clear();
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = (_stats['entries'] as num?)?.toInt() ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Second-Brain Memory'),
        actions: [
          IconButton(
            tooltip: 'Import text or Markdown',
            onPressed: _importing ? null : _importDocument,
            icon: _importing
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.file_upload_outlined),
          ),
          IconButton(
            tooltip: 'Clear all',
            onPressed: entries == 0 ? null : _clearAll,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Expanded(child: _stat('Entries', '$entries')),
                Expanded(child: _stat('Database', _formatBytes((_stats['databaseBytes'] as num?)?.toInt() ?? 0))),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: TextField(
              controller: _query,
              onChanged: (_) => _refresh(),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search your local memory',
                suffixIcon: IconButton(
                  onPressed: () { _query.clear(); _refresh(); },
                  icon: const Icon(Icons.close),
                ),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
          SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: _filters.map((filter) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  label: Text(filter),
                  selected: _filter == filter,
                  onSelected: (_) { setState(() => _filter = filter); _refresh(); },
                ),
              )).toList(),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _items.isEmpty
                    ? const Center(child: Text('No matching local memories.'))
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          final title = (item['title'] ?? '').toString();
                          final source = (item['source'] ?? 'memory').toString();
                          final body = (item['content'] ?? '').toString();
                          return Card(
                            child: ListTile(
                              title: Text(title.isEmpty ? source : title),
                              subtitle: Text(body, maxLines: 4, overflow: TextOverflow.ellipsis),
                              trailing: IconButton(
                                tooltip: 'Delete entry',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _delete(item),
                              ),
                            ),
                          );
                        },
                      ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              'Indexed content stays in the app-private local database. Text and Markdown imports are supported; PDF text extraction is not available in this build.',
              style: TextStyle(fontSize: 11, color: Colors.grey),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Widget _stat(String label, String value) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
              Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
            ],
          ),
        ),
      );

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
