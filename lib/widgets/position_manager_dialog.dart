import 'package:flutter/material.dart';
import '../models/panasonic_camera_config.dart';
import '../models/position.dart';
import '../services/position_store.dart';
import '../services/preset_name_store.dart';
import 'camera_preset_dropdown.dart';

class PositionManagerDialog extends StatefulWidget {
  final VoidCallback onSaved;
  final List<PanasonicCameraConfig> cameras;

  const PositionManagerDialog(
      {super.key, required this.onSaved, this.cameras = const []});

  @override
  State<PositionManagerDialog> createState() => _PositionManagerDialogState();
}

class _PositionManagerDialogState extends State<PositionManagerDialog> {
  List<Position> _positions = [];
  bool _loading = true;

  Position? _editingPosition;
  final TextEditingController _nameCtrl = TextEditingController();

  final List<_WorkingFraming> _framings = [];
  // Every framing-name controller this dialog creates, disposed with it.
  // Disposing one while its TextField may still be mounted is a framework
  // error, and the dialog is short-lived, so none is disposed earlier.
  final List<TextEditingController> _controllers = [];
  Map<String, Map<int, String>> _presetNamesByCamera = {};
  Map<String, Set<int>> _savedPresetsByCamera = {};
  String? _error;

  Iterable<String> get _cameraIps =>
      widget.cameras.map((c) => c.ipController.text);

  TextEditingController _controller(String text) {
    final c = TextEditingController(text: text);
    _controllers.add(c);
    return c;
  }

  @override
  void initState() {
    super.initState();
    _loadPositions();
    _loadPresetNames();
    _loadSavedPresets();
  }

  Future<void> _loadSavedPresets() async {
    final result = await loadSavedPresets(widget.cameras);
    if (mounted) setState(() => _savedPresetsByCamera = result);
  }

  Future<void> _loadPresetNames() async {
    final result = <String, Map<int, String>>{};
    for (final ip in _cameraIps) {
      result[ip] = await PresetNameStore.loadAll(ip);
    }
    if (mounted) setState(() => _presetNamesByCamera = result);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadPositions() async {
    final positions = await PositionStore.loadAll();
    if (mounted) setState(() { _positions = positions; _loading = false; });
  }

  void _startEditing(Position position) {
    _nameCtrl.text = position.name;
    final shown = _cameraIps.toSet();
    setState(() {
      _error = null;
      _framings
        ..clear()
        ..addAll([
          for (final f in position.framings)
            _WorkingFraming(
              id: f.id,
              name: _controller(f.name),
              // 1-based, as the dropdown shows them.
              shown: {
                for (final ip in shown)
                  ip: f.presets[ip] == null ? null : f.presets[ip]! + 1,
              },
              // Cameras not configured right now: never shown, never dropped.
              unseen: {
                for (final e in f.presets.entries)
                  if (!shown.contains(e.key)) e.key: e.value,
              },
            ),
        ]);
      _editingPosition = position;
    });
  }

  void _addNew() {
    _startEditing(Position(id: generatePositionId(), name: ''));
  }

  void _save() {
    if (_framings.any((f) => f.name.text.trim().isEmpty)) {
      setState(() => _error = 'Every framing needs a name');
      return;
    }
    final name = _nameCtrl.text.trim();
    final updated = Position(
      id: _editingPosition!.id,
      name: name.isEmpty ? 'New Position' : name,
      framings: [
        for (final f in _framings)
          Framing(
            id: f.id,
            name: f.name.text.trim(),
            presets: {
              ...f.unseen,
              for (final e in f.shown.entries)
                if (e.value != null) e.key: e.value! - 1,
            },
          ),
      ],
    );

    final newPositions = [..._positions];
    final idx = newPositions.indexWhere((p) => p.id == updated.id);
    if (idx >= 0) {
      newPositions[idx] = updated;
    } else {
      newPositions.add(updated);
    }

    PositionStore.saveAll(newPositions).then((_) => widget.onSaved());
    setState(() {
      _positions = newPositions;
      _framings.clear();
      _editingPosition = null;
    });
  }

  Future<void> _delete(String positionId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Position'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final newPositions = _positions.where((p) => p.id != positionId).toList();
    await PositionStore.saveAll(newPositions);
    widget.onSaved();
    if (mounted) setState(() => _positions = newPositions);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_editingPosition == null ? 'Manage Positions' : 'Edit Position'),
      content: SizedBox(
        width: _editingPosition == null ? 380 : 520,
        child: _editingPosition == null ? _buildList() : _buildEditor(),
      ),
      actions: _editingPosition == null
          ? [
              FilledButton.icon(
                onPressed: _addNew,
                icon: const Icon(Icons.add),
                label: const Text('Add Position'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ]
          : [
              TextButton(
                onPressed: () => setState(() {
                  _framings.clear();
                  _editingPosition = null;
                }),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: _save,
                child: const Text('Save'),
              ),
            ],
    );
  }

  Widget _buildList() {
    if (_loading) {
      return const SizedBox(
          height: 100, child: Center(child: CircularProgressIndicator()));
    }
    if (_positions.isEmpty) {
      return const SizedBox(
        height: 100,
        child: Center(
          child: Text(
            'No positions yet.\nTap "Add Position" to create one.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey),
          ),
        ),
      );
    }
    return ListView.separated(
      shrinkWrap: true,
      itemCount: _positions.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final position = _positions[i];
        return ListTile(
          leading: const Icon(Icons.place),
          title: Text(position.name),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.edit),
                onPressed: () => _startEditing(position),
              ),
              IconButton(
                icon: const Icon(Icons.delete, color: Colors.red),
                onPressed: () => _delete(position.id),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildEditor() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameCtrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Position Name',
              hintText: 'e.g. Lectern, Pulpit, Altar',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Framings', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          if (_framings.isEmpty)
            const Text(
              'Add framings if this spot is shot differently week to week '
              '(e.g. choir size).',
              style: TextStyle(color: Colors.grey),
            ),
          for (final f in _framings)
            Card(
              margin: const EdgeInsets.only(top: 8),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: f.name,
                            decoration: const InputDecoration(
                              labelText: 'Framing name',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete, color: Colors.red),
                          onPressed: () => setState(() => _framings.remove(f)),
                        ),
                      ],
                    ),
                    for (final camera in widget.cameras)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          children: [
                            SizedBox(width: 110, child: Text(camera.name)),
                            Expanded(
                              child: CameraPresetDropdown(
                                value: f.shown[camera.ipController.text],
                                presetNames: _presetNamesByCamera[
                                        camera.ipController.text] ??
                                    const {},
                                savedPresets: _savedPresetsByCamera[
                                    camera.ipController.text],
                                onChanged: (v) => setState(() =>
                                    f.shown[camera.ipController.text] = v),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => setState(() => _framings.add(_WorkingFraming(
                  id: generateFramingId(),
                  name: _controller(''),
                  shown: {for (final ip in _cameraIps) ip: null},
                  unseen: {},
                ))),
            icon: const Icon(Icons.add),
            label: const Text('Add framing'),
          ),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: Colors.red)),
        ],
      ),
    );
  }
}

class _WorkingFraming {
  final String id;
  final TextEditingController name;
  // cameraIp → 1-based preset (null for no shot), for configured cameras.
  final Map<String, int?> shown;
  // cameraIp → 0-based preset, for cameras not configured now. Kept as is.
  final Map<String, int> unseen;

  _WorkingFraming({
    required this.id,
    required this.name,
    required this.shown,
    required this.unseen,
  });
}
