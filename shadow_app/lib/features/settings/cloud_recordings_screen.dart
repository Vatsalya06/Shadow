import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../app/theme.dart';
import '../../core/widgets/shell_app_bar.dart';
import '../sos/cloud_storage_service.dart';
import '../sos/recording_delivery_service.dart';

/// Lists every recording this account has in cloud backup (all phones using
/// this email) so the user can delete old files and free storage. Deleting
/// here removes the cloud copy only — the gallery copy on the phone stays.
class CloudRecordingsScreen extends StatefulWidget {
  static const route = '/cloud-recordings';

  const CloudRecordingsScreen({super.key});

  @override
  State<CloudRecordingsScreen> createState() => _CloudRecordingsScreenState();
}

class _CloudRecordingsScreenState extends State<CloudRecordingsScreen> {
  List<CloudObjectInfo> _items = const [];
  bool _loading = true;
  String? _error;
  final Set<String> _deleting = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      RecordingDeliveryService.instance.applyCloudConfig();
      final items = await RecordingDeliveryService.instance.listCloudRecordings();
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceAll('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _preview(CloudObjectInfo item) async {
    final signed =
        await RecordingDeliveryService.instance.signedUrlFor(item.key);
    if (!mounted) return;
    if (signed == null || signed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not create a preview link for this recording.'),
        ),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _CloudPreviewScreen(
          item: item,
          url: signed,
          onDelete: () async {
            await _delete(item);
          },
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _delete(CloudObjectInfo item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete cloud recording?'),
        content: Text(
          '${item.fileName} will be deleted from cloud backup to free '
          'storage. The copy in your phone gallery is kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete from cloud'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deleting.add(item.key));
    final ok = await RecordingDeliveryService.instance.deleteCloudRecording(item);
    if (!mounted) return;
    setState(() => _deleting.remove(item.key));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok
            ? 'Cloud recording deleted. Storage freed — uploads will retry automatically.'
            : 'Delete failed. Check the Supabase storage DELETE policy, then try again.'),
      ),
    );
    if (ok) await _load();
  }

  String _fmtSize(int? bytes) {
    if (bytes == null) return 'size unknown';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _fmtShortSize(int? bytes) => _fmtSize(bytes);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final totalBytes = _items.fold<int>(0, (sum, i) => sum + (i.sizeBytes ?? 0));
    return Scaffold(
      appBar: const ShellAppBar(
        title: 'Cloud recordings',
        subtitle: 'Stored SOS recordings for your cloud account',
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? ListView(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    children: [
                      Card(
                        color: scheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          child: Text('Could not load cloud recordings:\n$_error'),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      FilledButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  )
                : _items.isEmpty
                    ? ListView(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        children: const [
                          SizedBox(height: 80),
                          Icon(Icons.cloud_off_outlined, size: 56),
                          SizedBox(height: 12),
                          Text(
                            'No cloud recordings found for this account yet.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      )
                    : ListView(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        children: [
                          Card(
                            color: scheme.secondaryContainer,
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpacing.md),
                              child: Text(
                                '${_items.length} recording(s) in cloud · '
                                '${_fmtShortSize(totalBytes)} used. '
                                'Deleting frees storage for new SOS uploads.',
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          for (final item in _items)
                            Card(
                              child: ListTile(
                                onTap: () => _preview(item),
                                leading: Icon(
                                  item.key.toLowerCase().endsWith('.mp4')
                                      ? Icons.videocam_outlined
                                      : Icons.audiotrack_outlined,
                                ),
                                title: Text(
                                  item.fileName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  [
                                    if (item.updatedAt != null)
                                      item.updatedAt!.toLocal().toString().split('.').first,
                                    _fmtSize(item.sizeBytes),
                                    'Tap to preview',
                                  ].join(' · '),
                                ),
                                trailing: _deleting.contains(item.key)
                                    ? const SizedBox(
                                        width: 24,
                                        height: 24,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : IconButton(
                                        tooltip: 'Delete from cloud',
                                        icon: const Icon(Icons.delete_outline),
                                        onPressed: () => _delete(item),
                                      ),
                              ),
                            ),
                        ],
                      ),
      ),
    );
  }
}

/// Full-screen preview of one cloud recording (video via video_player,
/// audio via audioplayers) with a delete action — preview first, then
/// decide whether to free the storage.
class _CloudPreviewScreen extends StatefulWidget {
  const _CloudPreviewScreen({
    required this.item,
    required this.url,
    required this.onDelete,
  });

  final CloudObjectInfo item;
  final String url;
  final Future<void> Function() onDelete;

  @override
  State<_CloudPreviewScreen> createState() => _CloudPreviewScreenState();
}

class _CloudPreviewScreenState extends State<_CloudPreviewScreen> {
  VideoPlayerController? _video;
  AudioPlayer? _audio;
  bool _ready = false;
  bool _playing = false;
  String? _error;
  bool _deleting = false;

  bool get _isVideo {
    final k = widget.item.key.toLowerCase();
    return k.endsWith('.mp4') || k.endsWith('.mov') || k.endsWith('.webm');
  }

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      if (_isVideo) {
        final controller =
            VideoPlayerController.networkUrl(Uri.parse(widget.url));
        _video = controller;
        await controller.initialize();
        if (!mounted) return;
        setState(() => _ready = true);
        await controller.play();
        setState(() => _playing = true);
        controller.addListener(() {
          if (mounted && controller.value.isPlaying != _playing) {
            setState(() => _playing = controller.value.isPlaying);
          }
        });
      } else {
        final player = AudioPlayer();
        _audio = player;
        player.onPlayerStateChanged.listen((state) {
          if (mounted) {
            setState(() => _playing = state == PlayerState.playing);
          }
        });
        await player.play(UrlSource(widget.url));
        setState(() => _ready = true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not play this recording: $e');
      }
    }
  }

  @override
  void dispose() {
    _video?.dispose();
    _audio?.dispose();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    if (_isVideo) {
      final controller = _video;
      if (controller == null || !controller.value.isInitialized) return;
      if (controller.value.isPlaying) {
        await controller.pause();
      } else {
        await controller.play();
      }
    } else {
      final player = _audio;
      if (player == null) return;
      if (_playing) {
        await player.pause();
      } else {
        await player.play(UrlSource(widget.url));
      }
    }
  }

  Future<void> _delete() async {
    setState(() => _deleting = true);
    await widget.onDelete();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final video = _video;
    return Scaffold(
      appBar: AppBar(title: Text(widget.item.fileName)),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Text(_error!),
                    )
                  : !_ready
                      ? const CircularProgressIndicator()
                      : _isVideo && video != null
                          ? SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AspectRatio(
                                    aspectRatio: video.value.aspectRatio > 0
                                        ? video.value.aspectRatio
                                        : 16 / 9,
                                    child: VideoPlayer(video),
                                  ),
                                  VideoProgressIndicator(
                                    video,
                                    allowScrubbing: true,
                                  ),
                                ],
                              ),
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.audiotrack_outlined,
                                  size: 72,
                                  color: scheme.primary,
                                ),
                                const SizedBox(height: 12),
                                const Text('Audio recording'),
                              ],
                            ),
            ),
          ),
          if (_ready)
            IconButton.filled(
              onPressed: _togglePlay,
              icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
              iconSize: 36,
            ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: scheme.error,
                  foregroundColor: scheme.onError,
                ),
                onPressed: _deleting ? null : _delete,
                icon: _deleting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.delete_outline),
                label: const Text('Delete from cloud'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
