import 'dart:io';

import 'package:flutter/services.dart';

import '../../utils/result.dart';
import 'file_picker_service.dart';

typedef IncomingPdf = ({int id, String name});

class IncomingPdfService {
  static const _channel = MethodChannel('ouli/pdf_open');

  const IncomingPdfService();

  void listen(VoidCallback? onPending) {
    if (onPending == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pending') onPending();
    });
  }

  Future<IncomingPdf?> take() async {
    final item = await _channel.invokeMapMethod<String, Object?>('take');
    if (item == null) return null;
    return (id: item['id'] as int, name: item['name'] as String);
  }

  Future<Result<SelectedFile>> stage(IncomingPdf pdf) async {
    try {
      final path = await _channel.invokeMethod<String>('stage', {'id': pdf.id});
      if (path == null) return Result.error(Exception('Missing incoming PDF'));
      return Result.ok(SelectedFile(name: pdf.name, path: path));
    } catch (error) {
      return Result.error(asException(error));
    }
  }

  Future<void> discard(Future<Result<SelectedFile>> staged) async {
    final result = await staged;
    if (result case Ok(value: SelectedFile(:final path?))) {
      try {
        await File(path).delete();
      } on FileSystemException {
        // Android can clear this temporary file with the application cache.
      }
    }
  }
}
