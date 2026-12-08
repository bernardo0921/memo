import 'package:material_ui/material_ui.dart';

import '../../../core/ai/ai_compute_settings.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.devices,
    required this.isLoadingDevices,
    required this.deviceLoadError,
    required this.settings,
    required this.engineStatus,
    required this.isApplying,
    required this.isBusy,
    required this.onRefreshDevices,
    required this.onApplySettings,
  });

  final List<AiComputeDevice> devices;
  final bool isLoadingDevices;
  final String? deviceLoadError;
  final AiComputeSettings settings;
  final AiEngineStatus engineStatus;
  final bool isApplying;
  final bool isBusy;
  final VoidCallback onRefreshDevices;
  final Future<void> Function(AiComputeSettings settings) onApplySettings;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _ink = Color(0xFF252923);
  static const _muted = Color(0xFF7C8179);
  static const _line = Color(0xFFE8E9E2);
  static const _green = Color(0xFF536B55);
  static const _paleGreen = Color(0xFFEAF0E8);

  late String _selectedDeviceId;
  late int _gpuLayers;
  String? _applyError;

  @override
  void initState() {
    super.initState();
    _selectedDeviceId = widget.settings.deviceId;
    _gpuLayers = widget.settings.gpuLayers;
  }

  @override
  void didUpdateWidget(SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      _selectedDeviceId = widget.settings.deviceId;
      _gpuLayers = widget.settings.gpuLayers;
    }
  }

  bool get _hasPendingChanges =>
      _selectedDeviceId != widget.settings.deviceId ||
      _gpuLayers != widget.settings.gpuLayers;

  Future<void> _apply({required bool forceLoad}) async {
    setState(() => _applyError = null);
    final next = AiComputeSettings(
      deviceId: _selectedDeviceId,
      gpuLayers: _selectedDeviceId == AiComputeSettings.cpuDeviceId
          ? 0
          : _gpuLayers == 0
          ? AiComputeSettings.autoGpuLayers
          : _gpuLayers,
    );
    try {
      await widget.onApplySettings(next);
    } catch (error) {
      if (mounted) {
        setState(() => _applyError = error.toString());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final gpuDevices = widget.devices.where((device) => device.isGpu).toList();
    final maxSliderLayers = widget.engineStatus.totalLayers > 0
        ? widget.engineStatus.totalLayers
        : 40;
    final customLayerValue =
        (_gpuLayers >= 0 ? _gpuLayers : (maxSliderLayers * 0.6).round()).clamp(
          0,
          maxSliderLayers,
        );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(36, 30, 36, 38),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Settings',
                          style: TextStyle(
                            color: _ink,
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Choose whether Memo runs its local AI model on your GPU or CPU.',
                          style: TextStyle(
                            color: _muted,
                            fontSize: 12,
                            height: 1.6,
                          ),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: widget.isLoadingDevices
                        ? null
                        : widget.onRefreshDevices,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Refresh GPUs'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _green,
                      side: const BorderSide(color: _line),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              _buildStatusCard(),
              const SizedBox(height: 24),
              const Text(
                'Execution device',
                style: TextStyle(
                  color: _ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Running on a GPU significantly speeds up local AI responses.',
                style: TextStyle(color: _muted, fontSize: 11),
              ),
              const SizedBox(height: 12),
              if (widget.isLoadingDevices)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.7,
                          color: _green,
                        ),
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Detecting available GPUs and compute backends…',
                        style: TextStyle(color: _muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              if (widget.deviceLoadError != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF1EF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE7C7C2)),
                  ),
                  child: Text(
                    'Could not enumerate compute devices: ${widget.deviceLoadError}',
                    style: const TextStyle(
                      color: Color(0xFF8F3F35),
                      fontSize: 12,
                    ),
                  ),
                ),
              _deviceTile(
                id: AiComputeSettings.autoDeviceId,
                title: 'Automatic (Recommended)',
                subtitle: gpuDevices.isNotEmpty
                    ? 'Uses the best detected GPU (${gpuDevices.first.name}) and fits layers to memory.'
                    : 'Uses the best available compute device automatically.',
                icon: Icons.auto_awesome_rounded,
              ),
              ...gpuDevices.map(
                (device) => _deviceTile(
                  id: device.id,
                  title: device.name,
                  subtitle: [
                    device.typeLabel,
                    if (device.backend.isNotEmpty) device.backend,
                    if (device.memoryLabel.isNotEmpty) device.memoryLabel,
                  ].join(' · '),
                  icon: Icons.memory_rounded,
                ),
              ),
              _deviceTile(
                id: AiComputeSettings.cpuDeviceId,
                title: 'CPU only',
                subtitle:
                    'Runs inference entirely on the processor using system RAM.',
                icon: Icons.developer_board_rounded,
              ),
              if (!widget.isLoadingDevices &&
                  widget.deviceLoadError == null &&
                  gpuDevices.isEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _line),
                  ),
                  child: const Text(
                    'No GPU backend devices were detected in this build. Inference will run on CPU.',
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                ),
              if (_selectedDeviceId != AiComputeSettings.cpuDeviceId) ...[
                const SizedBox(height: 24),
                const Text(
                  'GPU layer offloading',
                  style: TextStyle(
                    color: _ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Controls how many model layers run on GPU memory. Auto-fit prevents out-of-memory errors on 2 GB GPUs.',
                  style: TextStyle(color: _muted, fontSize: 11),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _modeChip(
                      label: 'Auto-fit (Recommended)',
                      selected: _gpuLayers == AiComputeSettings.autoGpuLayers,
                      onTap: () => setState(
                        () => _gpuLayers = AiComputeSettings.autoGpuLayers,
                      ),
                    ),
                    _modeChip(
                      label: 'All layers',
                      selected: _gpuLayers == AiComputeSettings.allGpuLayers,
                      onTap: () => setState(
                        () => _gpuLayers = AiComputeSettings.allGpuLayers,
                      ),
                    ),
                    _modeChip(
                      label: 'Custom',
                      selected: _gpuLayers >= 0,
                      onTap: () => setState(() => _gpuLayers = customLayerValue),
                    ),
                  ],
                ),
                if (_gpuLayers >= 0) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text(
                              'Layers on GPU',
                              style: TextStyle(
                                color: _ink,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '$customLayerValue / $maxSliderLayers',
                              style: const TextStyle(
                                color: _green,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        Slider(
                          value: customLayerValue.toDouble(),
                          min: 0,
                          max: maxSliderLayers.toDouble(),
                          divisions: maxSliderLayers,
                          activeColor: _green,
                          onChanged: (value) =>
                              setState(() => _gpuLayers = value.round()),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
              if (_applyError != null) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF1EF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE7C7C2)),
                  ),
                  child: Text(
                    _applyError!,
                    style: const TextStyle(
                      color: Color(0xFF8F3F35),
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 22),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: widget.isBusy || widget.isApplying
                        ? null
                        : () => _apply(forceLoad: true),
                    icon: widget.isApplying
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.check_rounded, size: 17),
                    label: Text(
                      widget.isApplying
                          ? 'Loading model…'
                          : _hasPendingChanges || !widget.engineStatus.isLoaded
                          ? 'Apply & load model'
                          : 'Reload model',
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: _green,
                      foregroundColor: Colors.white,
                    ),
                  ),
                  if (widget.isBusy) ...[
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Wait for the current AI response to finish before switching devices.',
                        style: TextStyle(color: _muted, fontSize: 11),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusCard() {
    final status = widget.engineStatus;
    final statusText = !status.isLoaded
        ? 'Model not loaded yet. It loads on your first question or when you click Apply & load model.'
        : status.offloadedLayers > 0
        ? 'Active: ${status.activeDeviceName} (${status.offloadedLayers}/${status.totalLayers} layers on GPU)'
        : 'Active: ${status.activeDeviceName} (CPU execution)';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: status.isLoaded ? _paleGreen : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _line),
      ),
      child: Row(
        children: [
          Icon(
            status.isLoaded
                ? Icons.check_circle_outline_rounded
                : Icons.hourglass_empty_rounded,
            size: 18,
            color: _green,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              statusText,
              style: const TextStyle(
                color: _ink,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _deviceTile({
    required String id,
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    final selected = _selectedDeviceId == id;
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      decoration: BoxDecoration(
        color: selected ? _paleGreen : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: selected ? _green : _line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() {
          _selectedDeviceId = id;
          if (id != AiComputeSettings.cpuDeviceId && _gpuLayers == 0) {
            _gpuLayers = AiComputeSettings.autoGpuLayers;
          }
        }),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
          child: Row(
            children: [
              Icon(icon, size: 19, color: selected ? _green : _muted),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: _ink,
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: const TextStyle(color: _muted, fontSize: 11),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 18,
                color: selected ? _green : _muted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modeChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: _paleGreen,
      backgroundColor: Colors.white,
      side: BorderSide(color: selected ? _green : _line),
      labelStyle: TextStyle(
        color: selected ? _green : _ink,
        fontSize: 12,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      ),
    );
  }
}
