import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/l10n/l10n.dart';
import '../../core/platform/app_files.dart';
import '../../core/services/document_manager.dart';
import '../../core/services/pdf_lock.dart';
import '../../core/services/pdf_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/pdf_password_dialog.dart';
import '../../core/widgets/scene3d.dart';

/// Tools → Password (Martin, 2026-12-16): put a password on a PDF, change it,
/// or remove it. The result is a new file in the ProDFOS folder; the original
/// is never changed.
class PasswordScreen extends StatefulWidget {
  /// The PDF open in the viewer, if the tool was opened from there.
  final String? path;
  const PasswordScreen({super.key, this.path});

  @override
  State<PasswordScreen> createState() => _PasswordScreenState();
}

enum _Mode { protect, remove }

class _PasswordScreenState extends State<PasswordScreen> {
  String? _path;
  Uint8List? _bytes;
  bool _wasLocked = false;
  _Mode _mode = _Mode.protect;
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _hidden = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final p = widget.path;
    if (p != null && p.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _use(p));
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['pdf'], withData: AppFiles.pickWithData);
    if (r == null || r.files.isEmpty) return;
    final path = await AppFiles.fromPicked(r.files.first);
    if (path != null && mounted) await _use(path);
  }

  Future<void> _use(String path) async {
    final bytes = await openPdfWithPassword(context, path);
    if (bytes == null || !mounted) return;
    setState(() {
      _path = path;
      _bytes = bytes;
      _wasLocked = PdfLock.wasLocked(path);
      _mode = _wasLocked ? _Mode.remove : _Mode.protect;
      _password.clear();
      _confirm.clear();
    });
  }

  String? get _problem {
    if (_mode == _Mode.remove) return null;
    if (_password.text.length < 4) return tr('At least 4 characters');
    if (_confirm.text != _password.text) return tr('The two passwords are not the same');
    return null;
  }

  Future<void> _save() async {
    final bytes = _bytes, path = _path;
    if (bytes == null || path == null || _problem != null || _busy) return;
    setState(() => _busy = true);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 16));
      final out = _mode == _Mode.protect ? PdfLock.protect(bytes, _password.text) : bytes;
      final base = fileNameOf(path).replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
      final suffix = _mode == _Mode.protect ? tr('protected') : tr('no password');
      final dir = await AppFiles.outputDir();
      final name = await PdfService.freeName(dir, '$base ($suffix).pdf');
      final outPath = AppFiles.join(dir, name);
      await AppFiles.writeBytes(outPath, out);
      if (!mounted) return;
      context.read<DocumentManager>().addToRecent(outPath, name);
      setState(() => _busy = false);
      _done(outPath, name);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Failed: {e}', {'e': e}))));
    }
  }

  void _done(String path, String name) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(children: [
          Icon(_mode == _Mode.protect ? Icons.lock_rounded : Icons.lock_open_rounded, color: AppTheme.brandGold),
          const SizedBox(width: 8),
          Expanded(child: Text(_mode == _Mode.protect ? tr('PDF protected') : tr('Password removed'))),
        ]),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('File: {name}', {'name': name})),
          const SizedBox(height: 8),
          Text(AppFiles.isWeb ? tr('Kept in this browser (Tools → Created files)') : tr('Saved to: ProDFOS folder'),
              style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 13)),
          Text(tr('The original file is not changed.'),
              style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 13)),
        ]),
        actions: [
          TextButton(onPressed: () { Navigator.pop(ctx); Navigator.of(context).maybePop(); }, child: Text(tr('Done'))),
          TextButton.icon(
            onPressed: () { Navigator.pop(ctx); AppFiles.share(path); },
            icon: Icon(AppFiles.isWeb ? Icons.download_rounded : Icons.share, size: 18),
            label: Text(AppFiles.isWeb ? tr('Download') : tr('Share')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    final ready = _bytes != null && problem == null && !_busy;
    final typed = _password.text.isNotEmpty || _confirm.text.isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Password'))),
      body: SafeArea(child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
          const SizedBox(height: 130, child: SceneView(scene: Scene.lock)),
          const SizedBox(height: 8),
          Text(tr('Lock a PDF so it asks for a password to open, or remove its password.'),
              textAlign: TextAlign.center, style: AppTheme.body(14, color: AppTheme.creamMuted)),
          const SizedBox(height: 20),

          // The file
          Card(child: ListTile(
            leading: Icon(_wasLocked ? Icons.lock_rounded : Icons.picture_as_pdf_rounded, color: AppTheme.brandGold),
            title: Text(_path == null ? tr('Choose a PDF') : fileNameOf(_path!), overflow: TextOverflow.ellipsis),
            subtitle: _path == null ? null : Text(_wasLocked ? tr('Protected by a password') : tr('No password')),
            trailing: TextButton(onPressed: _busy ? null : _pick, child: Text(_path == null ? tr('Choose') : tr('Change'))),
            onTap: _busy ? null : _pick,
          )),

          if (_bytes != null) ...[
            const SizedBox(height: 18),
            if (_wasLocked)
              SegmentedButton<_Mode>(
                segments: [
                  ButtonSegment(value: _Mode.remove, icon: const Icon(Icons.lock_open_rounded), label: Text(tr('Remove the password'))),
                  ButtonSegment(value: _Mode.protect, icon: const Icon(Icons.password_rounded), label: Text(tr('Change the password'))),
                ],
                selected: {_mode},
                onSelectionChanged: (s) => setState(() => _mode = s.first),
              ),
            const SizedBox(height: 18),
            if (_mode == _Mode.protect) ...[
              TextField(
                controller: _password,
                obscureText: _hidden,
                enableSuggestions: false,
                autocorrect: false,
                keyboardType: TextInputType.visiblePassword,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: _wasLocked ? tr('New password') : tr('Password'),
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.password_rounded),
                  suffixIcon: IconButton(
                    tooltip: _hidden ? tr('Show') : tr('Hide'),
                    icon: Icon(_hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                    onPressed: () => setState(() => _hidden = !_hidden),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _confirm,
                obscureText: _hidden,
                enableSuggestions: false,
                autocorrect: false,
                keyboardType: TextInputType.visiblePassword,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  labelText: tr('Confirm the password'),
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.check_rounded),
                  errorText: typed ? problem : null,
                ),
              ),
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.info_outline_rounded, size: 18, color: AppTheme.brandGold),
                const SizedBox(width: 8),
                Expanded(child: Text(
                  tr('Keep this password safe: without it, nobody can open the file, not even ProDFOS. Adobe Reader and other PDF readers will ask for it too.'),
                  style: AppTheme.body(12.5, color: AppTheme.creamFaint))),
              ]),
            ] else
              Text(tr('A copy without a password will be saved. Anyone who has this copy can open it.'),
                  style: AppTheme.body(13, color: AppTheme.creamMuted)),
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: ready ? _save : null,
              icon: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(_mode == _Mode.protect ? Icons.lock_rounded : Icons.lock_open_rounded),
              label: Text(_mode == _Mode.protect ? tr('Protect and save') : tr('Save without password')),
            ),
          ],
        ]),
      ))),
    );
  }
}
