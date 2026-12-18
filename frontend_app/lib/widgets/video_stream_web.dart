import 'dart:async';

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

class SyncedVideoController extends ChangeNotifier {
  final Map<String, web.HTMLVideoElement> _videos = {};
  Timer? _ticker;
  bool _playing = true;
  double _positionSeconds = 0;
  double _durationSeconds = 0;
  double _playbackRate = 1.0;

  bool get isPlaying => _playing;
  double get positionSeconds => _positionSeconds;
  double get durationSeconds => _durationSeconds;
  double get playbackRate => _playbackRate;
  bool get isReady => _durationSeconds > 0;

  void attach(String key, web.HTMLVideoElement video) {
    _videos[key] = video;
    _ticker ??= Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _synchronize(),
    );
    video.onLoadedMetadata.listen((_) {
      if (_videos[key] != video) return;
      if (video.duration.isFinite && video.duration > 0) {
        final duration = video.duration.toDouble();
        _durationSeconds = _durationSeconds == 0
            ? duration
            : _durationSeconds < duration
                ? _durationSeconds
                : duration;
      }
      _setTime(video, _positionSeconds);
      video.playbackRate = _playbackRate;
      if (_playing) {
        video.play();
      }
      notifyListeners();
    });
  }

  void detach(String key, web.HTMLVideoElement video) {
    if (_videos[key] != video) return;
    _videos.remove(key);
    if (_videos.isEmpty) {
      _ticker?.cancel();
      _ticker = null;
      _durationSeconds = 0;
    }
  }

  void _synchronize() {
    if (_videos.isEmpty) return;
    final leader = _videos.values.first;
    if (leader.duration.isFinite && leader.duration > 0) {
      _durationSeconds = leader.duration.toDouble();
    }
    if (leader.currentTime.isFinite) {
      _positionSeconds = leader.currentTime.toDouble();
    }
    if (_playing) {
      for (final video in _videos.values) {
        if ((video.currentTime - _positionSeconds).abs() > 0.10) {
          _setTime(video, _positionSeconds);
        }
        if (video.paused) {
          video.play();
        }
      }
    }
    notifyListeners();
  }

  void play() {
    _playing = true;
    for (final video in _videos.values) {
      _setTime(video, _positionSeconds);
      video.play();
    }
    notifyListeners();
  }

  void pause() {
    _playing = false;
    for (final video in _videos.values) {
      video.pause();
    }
    notifyListeners();
  }

  void toggle() => _playing ? pause() : play();

  void seek(double seconds) {
    final maximum = _durationSeconds > 0 ? _durationSeconds : seconds;
    _positionSeconds = seconds.clamp(0, maximum).toDouble();
    for (final video in _videos.values) {
      _setTime(video, _positionSeconds);
    }
    notifyListeners();
  }

  void skip(double seconds) => seek(_positionSeconds + seconds);

  void setPlaybackRate(double value) {
    if (!value.isFinite) return;
    _playbackRate = value.clamp(0.25, 2.0).toDouble();
    for (final video in _videos.values) {
      video.playbackRate = _playbackRate;
    }
    notifyListeners();
  }

  static void _setTime(web.HTMLVideoElement video, double seconds) {
    try {
      video.currentTime = seconds;
    } catch (_) {
      // Metadata may not be available during the first widget frame.
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    for (final video in _videos.values) {
      video.pause();
    }
    _videos.clear();
    super.dispose();
  }
}

Widget createVideoStreamWidget(String url) {
  return _MjpegStreamView(url: url);
}

class _MjpegStreamView extends StatefulWidget {
  const _MjpegStreamView({required this.url});

  final String url;

  @override
  State<_MjpegStreamView> createState() => _MjpegStreamViewState();
}

class _MjpegStreamViewState extends State<_MjpegStreamView> {
  // Request cancellation by replacing the MJPEG source. Detaching an image
  // alone is not explicit cleanup; an empty URL may fetch the current page.
  static const _releasedSource =
      'data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7';

  web.HTMLImageElement? _image;

  void _onElementCreated(Object element) {
    final image = element as web.HTMLImageElement;
    // Platform-view creation can complete after this widget has been removed.
    if (!mounted) {
      image.src = _releasedSource;
      return;
    }
    _image = image;
    image
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.border = 'none'
      ..style.objectFit = 'contain'
      ..style.backgroundColor = '#0b1220'
      ..src = widget.url;
  }

  @override
  void didUpdateWidget(covariant _MjpegStreamView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _image?.src = widget.url;
    }
  }

  @override
  void dispose() {
    _image?.src = _releasedSource;
    _image = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Flutter's shared tag factory avoids retaining one factory for every
    // camera/session URL. Each widget still owns a separate image element.
    return HtmlElementView.fromTagName(
      tagName: 'img',
      onElementCreated: _onElementCreated,
    );
  }
}

Widget createVideoFileWidget(
  String url, {
  SyncedVideoController? controller,
  String? streamKey,
}) {
  return _VideoFileView(
    key: ValueKey((url, controller, streamKey)),
    url: url,
    controller: controller,
    streamKey: streamKey ?? url,
  );
}

class _VideoFileView extends StatefulWidget {
  const _VideoFileView({
    super.key,
    required this.url,
    required this.controller,
    required this.streamKey,
  });

  final String url;
  final SyncedVideoController? controller;
  final String streamKey;

  @override
  State<_VideoFileView> createState() => _VideoFileViewState();
}

class _VideoFileViewState extends State<_VideoFileView> {
  web.HTMLVideoElement? _video;

  void _onElementCreated(Object element) {
    if (!mounted) return;
    final video = element as web.HTMLVideoElement;
    final controller = widget.controller;
    _video = video;
    video
      ..autoplay = controller?.isPlaying ?? true
      ..loop = true
      ..muted = true
      ..controls = false
      ..preload = 'auto'
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.border = 'none'
      ..style.objectFit = 'contain'
      ..style.backgroundColor = '#0b1220';
    video.setAttribute('playsinline', 'true');
    controller?.attach(widget.streamKey, video);
    video.playbackRate = controller?.playbackRate ?? 1.0;
    video.src = widget.url;
  }

  @override
  void dispose() {
    final video = _video;
    if (video != null) {
      widget.controller?.detach(widget.streamKey, video);
      video.pause();
      video.removeAttribute('src');
      video.load();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HtmlElementView.fromTagName(
        tagName: 'video',
        onElementCreated: _onElementCreated,
      );
}
