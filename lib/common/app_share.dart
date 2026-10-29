import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

/// iOS/iPad требуют ненулевой [ShareParams.sharePositionOrigin].
Future<void> shareXFilesFromContext(
  BuildContext context, {
  required List<XFile> files,
  String? subject,
  String? text,
}) async {
  final origin = _shareOriginForContext(context);
  await Share.shareXFiles(
    files,
    subject: subject,
    text: text,
    sharePositionOrigin: origin,
  );
}

Future<void> shareTextFromContext(
  BuildContext context, {
  required String text,
  String? subject,
}) async {
  final origin = _shareOriginForContext(context);
  await Share.share(
    text,
    subject: subject,
    sharePositionOrigin: origin,
  );
}

Rect _shareOriginForContext(BuildContext context) {
  final box = context.findRenderObject();
  if (box is RenderBox && box.hasSize) {
    final offset = box.localToGlobal(Offset.zero);
    final rect = offset & box.size;
    if (rect.width > 0 && rect.height > 0) {
      return rect;
    }
  }
  final size = MediaQuery.sizeOf(context);
  return Rect.fromLTWH(size.width * 0.5, size.height * 0.85, 1, 1);
}
