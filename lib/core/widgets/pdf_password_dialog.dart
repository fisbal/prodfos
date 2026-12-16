import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../platform/app_files.dart';
import '../services/pdf_lock.dart';
import '../theme/app_theme.dart';

/// Opens [path] for use: asks for the password if the PDF has one.
/// Returns the bytes to use (unlocked if needed), or null if the person cancelled.
Future<Uint8List?> openPdfWithPassword(BuildContext context, String path, {Uint8List? bytes}) async {
  final raw = bytes ?? await PdfLock.read(path);
  if (!PdfLock.needsPassword(raw)) return raw;
  if (!context.mounted) return null;
  final unlocked = await showDialog<Uint8List>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PasswordDialog(bytes: raw, fileName: fileNameOf(path)),
  );
  if (unlocked != null) PdfLock.remember(path, unlocked);
  return unlocked;
}

/// Same, for tools that only need the file to be usable: false if cancelled.
Future<bool> ensurePdfUnlocked(BuildContext context, String path) async =>
    await openPdfWithPassword(context, path) != null;

class _PasswordDialog extends StatefulWidget {
  final Uint8List bytes;
  final String fileName;
  const _PasswordDialog({required this.bytes, required this.fileName});

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _field = TextEditingController();
  bool _hidden = true;
  bool _busy = false;
  bool _wrong = false;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_field.text.isEmpty || _busy) return;
    setState(() { _busy = true; _wrong = false; });
    await Future<void>.delayed(const Duration(milliseconds: 16)); // let the spinner show
    final unlocked = PdfLock.unlock(widget.bytes, _field.text);
    if (!mounted) return;
    if (unlocked == null) {
      setState(() { _busy = false; _wrong = true; });
      _field.selection = TextSelection(baseOffset: 0, extentOffset: _field.text.length);
      return;
    }
    Navigator.of(context).pop(unlocked);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF101016),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: AppTheme.brandGold.withValues(alpha: 0.25)),
      ),
      title: Row(children: [
        const Icon(Icons.lock_rounded, color: AppTheme.brandGold),
        const SizedBox(width: 10),
        Expanded(child: Text(tr('Password required'))),
      ]),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('“{name}” is protected. Enter its password to open it.', {'name': widget.fileName}),
            style: AppTheme.body(14, color: AppTheme.creamMuted)),
        const SizedBox(height: 16),
        TextField(
          controller: _field,
          autofocus: true,
          obscureText: _hidden,
          enableSuggestions: false,
          autocorrect: false,
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _open(),
          onChanged: (_) { if (_wrong) setState(() => _wrong = false); },
          decoration: InputDecoration(
            labelText: tr('Password'),
            errorText: _wrong ? tr('Wrong password. Try again.') : null,
            suffixIcon: IconButton(
              tooltip: _hidden ? tr('Show') : tr('Hide'),
              icon: Icon(_hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded),
              onPressed: () => setState(() => _hidden = !_hidden),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(tr('The file is not changed. The password is only used to open it.'),
            style: AppTheme.body(12, color: AppTheme.creamFaint)),
      ]),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
        FilledButton(
          onPressed: _busy ? null : _open,
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(tr('Open')),
        ),
      ],
    );
  }
}
