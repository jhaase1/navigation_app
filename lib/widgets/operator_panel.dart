import 'package:flutter/material.dart';
import '../models/controllable_device.dart';
import '../models/operator_profile.dart';
import '../models/panasonic_camera_config.dart';
import '../models/panasonic_device.dart';
import '../models/roland_device.dart';
import '../services/abstract/roland_service_abstract.dart';
import '../services/preset_name_store.dart';
import '../services/service_recorder.dart';
import '../services/visibility_store.dart';
import '../utils/panel_rows.dart';

class OperatorPanel extends StatefulWidget {
  final OperatorProfile operator;
  final RolandServiceAbstract? rolandService;
  final ValueNotifier<bool>? rolandConnected;
  final TextEditingController? rolandIpController;
  final List<PanasonicCameraConfig> cameras;
  final ValueChanged<String> onResponse;
  /// Where failures go. Falls back to [onResponse] when not given, so a
  /// caller that only wants text still gets every message.
  final ValueChanged<String>? onFailure;

  /// The shared recording, started from Settings. While it is recording,
  /// every action fired here is added as a step.
  final ServiceRecorder? recorder;

  const OperatorPanel({
    super.key,
    required this.operator,
    required this.rolandService,
    required this.rolandConnected,
    required this.cameras,
    required this.onResponse,
    this.onFailure,
    this.rolandIpController,
    this.recorder,
  });

  @override
  State<OperatorPanel> createState() => _OperatorPanelState();
}

class _OperatorPanelState extends State<OperatorPanel> {

  void _fail(String message) =>
      (widget.onFailure ?? widget.onResponse)(message);
  late List<ControllableDevice> _devices;
  int _selectedDeviceIndex = 0;
  final Map<int, Map<int, String>> _namesByDevice = {};
  final Map<int, Set<int>> _hiddenByDevice = {};
  final List<VoidCallback> _deviceListeners = [];
  final ScrollController _scrollController = ScrollController();

  // Each device's storageKey is dynamic (e.g. RolandDevice reads the IP via
  // a closure), so it can change under an unchanged device instance -- e.g.
  // Settings -> Connections mutating the shared TextEditingController.
  // Tracked here so didUpdateWidget can tell the cached names/visibility
  // apart from stale ones and reload.
  late List<String> _lastStorageKeys;

  @override
  void initState() {
    super.initState();
    _buildDevices();
    _lastStorageKeys = _devices.map((d) => d.storageKey).toList();
    _setupListeners();
    _loadNames(_selectedDeviceIndex);
    _loadVisibility(_selectedDeviceIndex);
    VisibilityStore.changes.addListener(_onVisibilityChangedElsewhere);
  }

  void _onVisibilityChangedElsewhere() => _loadVisibility(_selectedDeviceIndex);

  void _buildDevices() {
    _devices = [
      RolandDevice(
        service: () => widget.rolandService,
        connected: widget.rolandConnected ?? ValueNotifier(false),
        ip: () => widget.rolandIpController?.text ?? '',
      ),
      ...widget.cameras.map(PanasonicDevice.new),
    ];
  }

  @override
  void didUpdateWidget(OperatorPanel old) {
    super.didUpdateWidget(old);
    // Settings -> Connections replaces the camera configs inside the same
    // list. Devices still wrapping the old ones would drive disposed
    // configs: every preset "not connected" until the tab was left.
    final current = _devices.skip(1).map((d) => (d as PanasonicDevice).camera);
    if (current.length != widget.cameras.length ||
        !current.indexed.every((e) => identical(e.$2, widget.cameras[e.$1]))) {
      _removeListeners();
      _buildDevices();
      _setupListeners();
      _namesByDevice.clear();
      _hiddenByDevice.clear();
      _lastStorageKeys = _devices.map((d) => d.storageKey).toList();
      if (_selectedDeviceIndex >= _devices.length) _selectedDeviceIndex = 0;
      _loadNames(_selectedDeviceIndex);
      _loadVisibility(_selectedDeviceIndex);
      _refresh();
      return;
    }
    final keys = _devices.map((d) => d.storageKey).toList();
    for (var i = 0; i < keys.length; i++) {
      if (keys[i] != _lastStorageKeys[i]) {
        // This device's effective storage key changed (e.g. the Roland IP
        // was edited in Settings -> Connections) -- the cached names/hidden
        // set were loaded under the old key, so drop them and reload if
        // this device is the one currently on screen.
        _namesByDevice.remove(i);
        _hiddenByDevice.remove(i);
        if (i == _selectedDeviceIndex) {
          _loadNames(i);
          _loadVisibility(i);
        }
      }
    }
    _lastStorageKeys = keys;
    setState(() {});
  }

  @override
  void dispose() {
    VisibilityStore.changes.removeListener(_onVisibilityChangedElsewhere);
    _removeListeners();
    _scrollController.dispose();
    super.dispose();
  }

  void _setupListeners() {
    for (int i = 0; i < _devices.length; i++) {
      void listener() {
        if (_devices[i].isConnected && _selectedDeviceIndex == i) {
          _refresh();
        }
      }
      _deviceListeners.add(listener);
      _devices[i].connectionListenable.addListener(listener);
    }
  }

  void _removeListeners() {
    for (int i = 0; i < _devices.length; i++) {
      _devices[i].connectionListenable.removeListener(_deviceListeners[i]);
    }
    _deviceListeners.clear();
  }

  Future<void> _loadNames(int deviceIndex) async {
    final names =
        await PresetNameStore.loadAll(_devices[deviceIndex].storageKey);
    if (mounted) setState(() => _namesByDevice[deviceIndex] = names);
  }

  Future<void> _loadVisibility(int deviceIndex) async {
    final visibility =
        await VisibilityStore.loadAll(_devices[deviceIndex].storageKey);
    final hidden = {
      for (final entry in visibility.entries)
        if (entry.value == ItemVisibility.hidden) entry.key,
    };
    if (mounted) setState(() => _hiddenByDevice[deviceIndex] = hidden);
  }

  Future<void> _refresh() async {
    final idx = _selectedDeviceIndex;
    if (mounted) setState(() {});
    try {
      await _devices[idx].refreshItems();
    } catch (e) {
      if (mounted) _fail('Error fetching data: $e');
    }
    if (mounted) setState(() {});
  }

  void _onDeviceSelected(int index) {
    setState(() => _selectedDeviceIndex = index);
    _loadNames(index);
    _loadVisibility(index);
    _refresh();
  }

  Future<void> _executeItem(int index) async {
    final device = _devices[_selectedDeviceIndex];
    try {
      widget.onResponse(await device.execute(index));
      final recorder = widget.recorder;
      if (recorder != null && recorder.isRecording) {
        recorder.recordStep(device.toServiceStep(index));
      }
    } catch (e) {
      _fail('$e');
    }
  }

  List<int> _visibleIndices(ControllableDevice device) {
    final allowed = widget.operator.items[device.storageKey];
    final base = allowed == null
        ? (widget.operator.isDefault ? device.itemIndices : <int>[])
        : device.itemIndices.where(allowed.toSet().contains).toList();

    // A hidden item is suppressed for every operator, including one whose
    // allow-list explicitly names it.
    final hidden = _hiddenByDevice[_selectedDeviceIndex] ?? const <int>{};
    return hidden.isEmpty
        ? base
        : base.where((i) => !hidden.contains(i)).toList();
  }

  static int _optimalCols(
      int count, double width, double height, double spacing) {
    int best = 1;
    double bestArea = 0;
    for (int c = 1; c <= count; c++) {
      final r = (count / c).ceil();
      final bw = (width - (c - 1) * spacing) / c;
      final bh = (height - (r - 1) * spacing) / r;
      if (bw <= 0 || bh <= 0) continue;
      final area = bw * bh;
      if (area > bestArea) {
        bestArea = area;
        best = c;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final device = _devices[_selectedDeviceIndex];
    final names = _namesByDevice[_selectedDeviceIndex] ?? {};
    final indices = _visibleIndices(device);

    return Card(
      margin: const EdgeInsets.all(8.0),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ToggleButtons(
                      isSelected: List.generate(
                          _devices.length, (i) => i == _selectedDeviceIndex),
                      onPressed: _onDeviceSelected,
                      children: _devices
                          .map((d) => Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16.0),
                                child: Text(d.name),
                              ))
                          .toList(),
                    ),
                  ),
                ),
              ],
            ),
            if (device.isLoadingItems) ...[
              const SizedBox(height: 8),
              const Row(children: [
                SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 8),
                Text('Loading presets…'),
              ]),
            ],
            const SizedBox(height: 12),
            Expanded(
              child: indices.isEmpty && !device.isLoadingItems
                  ? Center(
                      child: Text(
                        device.itemIndices.isEmpty
                            ? 'No items available for this device.'
                            : 'No items configured for ${widget.operator.name}.\n'
                                'Go to Settings → Manage Operators to add items.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.grey),
                      ),
                    )
                  : LayoutBuilder(builder: (context, constraints) {
                      const spacing = 4.0;
                      const maxCols = 5;
                      const maxRows = 5;
                      // An authored layout for this device wins; otherwise
                      // flow the visible indices into the best-fitting grid.
                      final arranged = arrangeRows(
                          widget.operator.rows[device.storageKey], indices);
                      final int cols;
                      final List<List<int>> gridRows;
                      if (arranged != null) {
                        gridRows = arranged;
                        cols = arranged.fold<int>(
                            0, (m, r) => r.length > m ? r.length : m);
                      } else {
                        cols = _optimalCols(
                          indices.length,
                          constraints.maxWidth,
                          constraints.maxHeight,
                          spacing,
                        ).clamp(1, maxCols);
                        gridRows = [
                          for (var s = 0; s < indices.length; s += cols)
                            indices.sublist(
                                s,
                                s + cols < indices.length
                                    ? s + cols
                                    : indices.length),
                        ];
                      }
                      final bw =
                          (constraints.maxWidth - (cols - 1) * spacing) / cols;
                      final bh =
                          (constraints.maxHeight - (maxRows - 1) * spacing) /
                              maxRows;
                      return Scrollbar(
                        controller: _scrollController,
                        child: SingleChildScrollView(
                          controller: _scrollController,
                          child: Column(
                            children: List.generate(gridRows.length, (row) {
                              final rowItems = gridRows[row];
                              return Padding(
                                padding:
                                    EdgeInsets.only(top: row == 0 ? 0 : spacing),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: rowItems.asMap().entries.map((e) {
                                    final label =
                                        device.labelFor(e.value, names[e.value]);
                                    return Padding(
                                      padding: EdgeInsets.only(
                                          left: e.key == 0 ? 0 : spacing),
                                      child: SizedBox(
                                        width: bw,
                                        height: bh,
                                        child: Tooltip(
                                          message: label,
                                          child: FilledButton(
                                            style: FilledButton.styleFrom(
                                              shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          8.0)),
                                              padding:
                                                  const EdgeInsets.all(8.0),
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                            ),
                                            onPressed: () =>
                                                _executeItem(e.value),
                                            child: FittedBox(
                                              fit: BoxFit.contain,
                                              child: Text(label,
                                                  textAlign: TextAlign.center),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              );
                            }),
                          ),
                        ),
                      );
                    }),
            ),
          ],
        ),
      ),
    );
  }
}
