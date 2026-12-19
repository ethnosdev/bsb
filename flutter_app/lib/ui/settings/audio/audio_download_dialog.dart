import 'dart:async';

import 'package:bsb/infrastructure/audio/audio_download_service.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_url_resolver.dart';
import 'package:bsb/infrastructure/screen_wake_service.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';

enum _DialogPhase { downloading, interrupted, insufficientStorage }

/// Non-dismissible foreground modal dialog for downloading a book or a single
/// chapter while holding the `'audio_download'` screen wake lease.
class AudioDownloadDialog extends StatefulWidget {
  final AudioDownloadService downloadService;
  final AudioVoice voice;
  final int bookId;
  final int? chapter;
  final ScreenWakeService? wakeService;

  const AudioDownloadDialog({
    super.key,
    required this.downloadService,
    required this.voice,
    required this.bookId,
    this.chapter,
    this.wakeService,
  });

  static Future<void> showBook(
    BuildContext context, {
    required AudioDownloadService downloadService,
    required AudioVoice voice,
    required int bookId,
    ScreenWakeService? wakeService,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AudioDownloadDialog(
        downloadService: downloadService,
        voice: voice,
        bookId: bookId,
        wakeService: wakeService,
      ),
    );
  }

  static Future<void> showChapter(
    BuildContext context, {
    required AudioDownloadService downloadService,
    required AudioVoice voice,
    required int bookId,
    required int chapter,
    ScreenWakeService? wakeService,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AudioDownloadDialog(
        downloadService: downloadService,
        voice: voice,
        bookId: bookId,
        chapter: chapter,
        wakeService: wakeService,
      ),
    );
  }

  @override
  State<AudioDownloadDialog> createState() => _AudioDownloadDialogState();
}

class _AudioDownloadDialogState extends State<AudioDownloadDialog> {
  AudioCancelToken? _cancelToken;
  _DialogPhase _phase = _DialogPhase.downloading;
  AudioDownloadErrorKind? _errorKind;
  bool _isCancelling = false;
  bool _hasWakeLease = false;

  BookDownloadProgress? _bookProgress;
  double? _singleChapterProgress;
  int _interruptedCompleted = 0;
  int _interruptedTotal = 0;

  bool get _isSingleChapter => widget.chapter != null;

  ScreenWakeService? get _effectiveWakeService {
    if (widget.wakeService != null) return widget.wakeService;
    if (getIt.isRegistered<ScreenWakeService>()) {
      return getIt<ScreenWakeService>();
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_startAttempt());
  }

  void _acquireWakeLock() {
    if (_hasWakeLease) return;
    _hasWakeLease = true;
    unawaited(_effectiveWakeService?.acquire('audio_download'));
  }

  void _releaseWakeLock() {
    if (!_hasWakeLease) return;
    _hasWakeLease = false;
    unawaited(_effectiveWakeService?.release('audio_download'));
  }

  Future<void> _startAttempt() async {
    final token = AudioCancelToken();
    _cancelToken = token;
    _acquireWakeLock();

    if (mounted) {
      setState(() {
        _phase = _DialogPhase.downloading;
        _errorKind = null;
        _isCancelling = false;
        _singleChapterProgress = null;
        _bookProgress = null;
      });
    }

    try {
      if (_isSingleChapter) {
        await widget.downloadService.downloadChapter(
          widget.voice,
          widget.bookId,
          widget.chapter!,
          cancelToken: token,
          onProgress: (p) {
            if (!mounted) return;
            setState(() {
              _singleChapterProgress = p;
            });
          },
        );
        _releaseWakeLock();
        if (mounted) {
          Navigator.of(context).pop();
        }
      } else {
        final result = await widget.downloadService.downloadBook(
          widget.voice,
          widget.bookId,
          cancelToken: token,
          onProgress: (p) {
            if (!mounted) return;
            setState(() {
              _bookProgress = p;
            });
          },
        );
        _releaseWakeLock();
        if (!mounted) return;
        switch (result.status) {
          case BookDownloadStatus.completed:
          case BookDownloadStatus.cancelled:
            Navigator.of(context).pop();
          case BookDownloadStatus.insufficientStorage:
            setState(() {
              _phase = _DialogPhase.insufficientStorage;
            });
          case BookDownloadStatus.interrupted:
            setState(() {
              _phase = _DialogPhase.interrupted;
              _errorKind = result.errorKind;
              _interruptedCompleted = result.completedInBatch;
              _interruptedTotal = result.totalInBatch;
            });
        }
      }
    } on AudioDownloadException catch (e) {
      _releaseWakeLock();
      if (!mounted) return;
      if (e.kind == AudioDownloadErrorKind.cancelled) {
        Navigator.of(context).pop();
      } else if (e.kind == AudioDownloadErrorKind.insufficientStorage) {
        setState(() {
          _phase = _DialogPhase.insufficientStorage;
          _errorKind = e.kind;
        });
      } else {
        setState(() {
          _phase = _DialogPhase.interrupted;
          _errorKind = e.kind;
        });
      }
    } catch (_) {
      _releaseWakeLock();
      if (!mounted) return;
      setState(() {
        _phase = _DialogPhase.interrupted;
        _errorKind = AudioDownloadErrorKind.serverError;
      });
    } finally {
      _releaseWakeLock();
    }
  }

  void _onCancelPressed() {
    if (_isCancelling) return;
    setState(() {
      _isCancelling = true;
    });
    _cancelToken?.cancel();
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _releaseWakeLock();
    super.dispose();
  }

  String _titleText() {
    if (_isSingleChapter) {
      return const AudioUrlResolver().getChapterTitle(
        widget.bookId,
        widget.chapter!,
      );
    }
    return bookIdToBookNameMap[widget.bookId] ?? 'Book ${widget.bookId}';
  }

  String _dialogTitle(String targetName) {
    switch (_phase) {
      case _DialogPhase.downloading:
        return 'Downloading $targetName';
      case _DialogPhase.interrupted:
        final isConnectionError =
            _errorKind == null ||
            _errorKind == AudioDownloadErrorKind.offline ||
            _errorKind == AudioDownloadErrorKind.timeout;
        return isConnectionError ? 'Download Interrupted' : 'Download Failed';
      case _DialogPhase.insufficientStorage:
        return 'Not Enough Storage';
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = _titleText();

    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(_dialogTitle(title)),
        content: _buildContent(),
        actions: _buildActions(),
      ),
    );
  }

  Widget _buildContent() {
    switch (_phase) {
      case _DialogPhase.downloading:
        if (_isSingleChapter) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: _singleChapterProgress),
              const SizedBox(height: 12),
              const Text('Keep app open while downloading'),
            ],
          );
        }
        final bp = _bookProgress;
        final total = bp?.totalInBatch ?? 0;
        final completed = bp?.completedInBatch ?? 0;
        final currentNum = total > 0 ? (completed + 1).clamp(1, total) : 0;
        final overallProgress = total > 0
            ? ((completed + (bp?.currentChapterProgress ?? 0.0)) / total)
                  .clamp(0.0, 1.0)
            : null;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              total > 0
                  ? 'Chapter $currentNum of $total'
                  : 'Preparing download...',
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: overallProgress),
            const SizedBox(height: 12),
            const Text('Keep app open while downloading'),
          ],
        );

      case _DialogPhase.interrupted:
        final isConnectionError =
            _errorKind == null ||
            _errorKind == AudioDownloadErrorKind.offline ||
            _errorKind == AudioDownloadErrorKind.timeout;
        if (_isSingleChapter) {
          return Text(
            isConnectionError
                ? 'Unable to download ${_titleText()}. Check your internet connection and try again.'
                : 'Unable to download ${_titleText()} due to a server error. Please try again.',
          );
        }
        return Text(
          isConnectionError
              ? 'Downloaded $_interruptedCompleted of $_interruptedTotal chapters — connection interrupted'
              : 'Downloaded $_interruptedCompleted of $_interruptedTotal chapters — server error',
        );

      case _DialogPhase.insufficientStorage:
        return const Text('Not enough storage space');
    }
  }

  List<Widget> _buildActions() {
    switch (_phase) {
      case _DialogPhase.downloading:
        return [
          TextButton(
            onPressed: _isCancelling ? null : _onCancelPressed,
            child: const Text('Cancel'),
          ),
        ];

      case _DialogPhase.interrupted:
        return [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () => unawaited(_startAttempt()),
            child: Text(_isSingleChapter ? 'Retry' : 'Retry Remaining'),
          ),
        ];

      case _DialogPhase.insufficientStorage:
        return [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ];
    }
  }
}
