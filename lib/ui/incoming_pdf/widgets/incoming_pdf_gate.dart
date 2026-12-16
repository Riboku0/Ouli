import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../data/services/incoming_pdf_service.dart';
import '../../../routing/app_navigator.dart';
import '../../core/ui/core_ui.dart';

/// Starts after the app theme and Navigator are available, including cold opens.
class IncomingPdfGate extends StatefulWidget {
  const IncomingPdfGate({super.key, required this.child});

  final Widget child;

  @override
  State<IncomingPdfGate> createState() => _IncomingPdfGateState();
}

class _IncomingPdfGateState extends State<IncomingPdfGate> {
  final _service = const IncomingPdfService();
  bool _requested = false;
  bool _draining = false;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (!_isAndroid) return;
    _service.listen(_request);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _request();
    });
  }

  void _request() {
    _requested = true;
    if (!_draining) unawaited(_drain());
  }

  Future<void> _drain() async {
    _draining = true;
    try {
      while (mounted && _requested) {
        _requested = false;
        final pdf = await _service.take();
        if (pdf == null) continue;
        _requested = true;
        final staged = _service.stage(pdf);
        try {
          if (!mounted) return;
          final lecture = await AppNavigator.choosePdfDestination(
            context,
            name: pdf.name,
            staged: staged,
          );
          if (mounted && lecture != null) {
            unawaited(AppNavigator.openDocument(context, lecture));
          }
        } finally {
          unawaited(_service.discard(staged));
        }
      }
    } on MissingPluginException {
      // The channel is only provided by the Android runner.
    } catch (_) {
      if (mounted) {
        showAppMessage(
          context,
          AppStrings.of(context).incomingPdfUnavailable,
          tone: MessageTone.error,
        );
      }
    } finally {
      _draining = false;
    }
  }

  @override
  void dispose() {
    if (_isAndroid) _service.listen(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
