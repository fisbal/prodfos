import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../core/platform/pdfjs_copy.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';
import '../../core/theme/app_theme.dart';
import '../../core/platform/app_files.dart';
import '../../core/services/document_manager.dart';
import '../../core/services/pdf_edit_service.dart';
import 'page_canvas_screen.dart';
import 'page_organizer_screen.dart';
import '../../core/l10n/l10n.dart';
import '../../core/widgets/pdf_password_dialog.dart';
import '../../core/widgets/save_name_dialog.dart';

class EditorScreen extends StatefulWidget {
  final String filePath;
  const EditorScreen({super.key, required this.filePath});

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  Uint8List? _bytes;
  // pdf.js's own copy for the viewer (web), remade when the document changes.
  Uint8List? _viewCopy;
  int _viewCopyVersion = -1;
  int _version = 0;
  final List<Uint8List> _undo = [];
  PdfViewerController _controller = PdfViewerController();
  PdfAnnotationMode _markup = PdfAnnotationMode.none;
  int _page = 1;
  int _pageCount = 0;
  bool _dirty = false;
  bool _busy = false;
  String? _error;

  static const _gold = AppTheme.brandGold;

  String get _fileName => fileNameOf(widget.filePath);
  /// The name the person gives the saved copy (tap the title to change it): the file's own name at first.
  late String _saveName = _fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');

  Future<void> _rename() async {
    final c = TextEditingController(text: _saveName);
    c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    final v = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(tr('Rename')),
      content: TextField(key: const Key('rename-field'), controller: c, autofocus: true,
        decoration: InputDecoration(labelText: tr('File name'), suffixText: '.pdf'),
        onSubmitted: (t) => Navigator.pop(ctx, t)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
        FilledButton(key: const Key('rename-ok'), onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('OK'))),
      ],
    ));
    Future.delayed(const Duration(seconds: 1), c.dispose);
    if (v != null && v.trim().isNotEmpty && mounted) setState(() { _saveName = v.trim(); _dirty = true; });
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final b = await openPdfWithPassword(context, widget.filePath);
      if (!mounted) return;
      if (b == null) {
        setState(() => _error = tr('This PDF is protected by a password.'));
        return;
      }
      setState(() => _bytes = b);
    } catch (e) {
      setState(() => _error = tr('Could not open file:\n{e}', {'e': e}));
    }
  }

  // ── Core flow ────────────────────────────────────────────
  /// Current document INCLUDING highlights and filled form fields made in the viewer.
  Future<Uint8List> _snapshot() async =>
      Uint8List.fromList(await _controller.saveDocument());

  void _commit(Uint8List before, Uint8List after) {
    final old = _controller;
    setState(() {
      _undo.add(before);
      if (_undo.length > 20) _undo.removeAt(0);
      _bytes = after;
      _version++;
      _controller = PdfViewerController();
      _dirty = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  void _setMarkup(PdfAnnotationMode m) {
    final next = _markup == m ? PdfAnnotationMode.none : m;
    setState(() {
      _markup = next;
      if (next != PdfAnnotationMode.none) _dirty = true;
    });
    _controller.annotationMode = next;
  }

  Future<void> _openCanvas(CanvasTool tool) async {
    if (_busy) return;
    _setMarkupOff();
    setState(() => _busy = true);
    try {
      final base = await _snapshot();
      if (!mounted) return;
      final result = await Navigator.push<Uint8List>(
        context,
        MaterialPageRoute(builder: (_) =>
            PageCanvasScreen(bytes: base, pageIndex: _page - 1, initialTool: tool)),
      );
      if (result != null && mounted) _commit(base, result);
    } catch (e) {
      _snack(tr('Could not open editor: {e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPages() async {
    if (_busy) return;
    _setMarkupOff();
    setState(() => _busy = true);
    try {
      final base = await _snapshot();
      if (!mounted) return;
      final result = await Navigator.push<Uint8List>(
        context,
        MaterialPageRoute(builder: (_) => PageOrganizerScreen(bytes: base)),
      );
      if (result != null && mounted) {
        _page = 1;
        _commit(base, result);
      }
    } catch (e) {
      _snack(tr('Could not open pages: {e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setMarkupOff() {
    if (_markup != PdfAnnotationMode.none) {
      _controller.annotationMode = PdfAnnotationMode.none;
      setState(() => _markup = PdfAnnotationMode.none);
    }
  }

  void _undoLast() {
    if (_undo.isEmpty) return;
    final old = _controller;
    setState(() {
      _bytes = _undo.removeLast();
      _version++;
      _controller = PdfViewerController();
      _markup = PdfAnnotationMode.none;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  Future<void> _save() async {
    if (_busy) return;
    _setMarkupOff();
    setState(() => _busy = true);
    try {
      final out = await _snapshot();
      if (!mounted) return;
      final folder = AppFiles.placeOf(AppFiles.join(await AppFiles.outputDir(), 'x.pdf'));
      if (!mounted) return;
      final choice = await askSaveNameAndPlace(context, folder: folder, proposed: _saveName, title: tr('Save'));
      if (choice == null) return;
      final path = await PdfEditService.saveEdited(out, _fileName, name: choice.name);
      final name = fileNameOf(path);
      String? copy;
      if (choice.elsewhere) {
        try { copy = await AppFiles.saveCopyAs(path, name); } catch (_) { copy = null; }
      }
      if (!mounted) return;
      context.read<DocumentManager>().addToRecent(path, name);
      setState(() { _dirty = false; _saveName = name.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), ''); });
      _showSaved(path, name, copy: copy, askedCopy: choice.elsewhere);
    } catch (e) {
      _snack(tr('Save failed: {e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showSaved(String path, String name, {String? copy, bool askedCopy = false}) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Row(children: [
          Icon(Icons.check_circle, color: Colors.green, size: 24),
          SizedBox(width: 8),
          Text(tr('Saved')),
        ]),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, key: const Key('saved-name'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.folder_rounded, size: 18),
            const SizedBox(width: 6),
            Expanded(child: Text(tr('Saved in: {place}', {'place': AppFiles.placeOf(path)}))),
          ]),
          if (!AppFiles.isWeb)
            Padding(padding: const EdgeInsets.only(left: 24, top: 2),
              child: SelectableText(path, style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12))),
          if (askedCopy) ...[
            const SizedBox(height: 6),
            Text(copy != null ? tr('A copy was also saved where you chose.') : tr('No copy elsewhere: the choice was cancelled.'),
              style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13)),
          ],
          const SizedBox(height: 6),
          Text(tr('Your original file is untouched.'), style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 13)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Keep editing'))),
          TextButton.icon(
            onPressed: () { Navigator.pop(ctx); AppFiles.share(path); },
            icon: Icon(AppFiles.isWeb ? Icons.download_rounded : Icons.share, size: 18),
            label: Text(AppFiles.isWeb ? tr('Download') : tr('Share')),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              context.pushReplacement('/viewer?path=${Uri.encodeComponent(path)}');
            },
            icon: const Icon(Icons.visibility_rounded, size: 18), label: Text(tr('Open')),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Unsaved changes')),
        content: Text(tr('Save your edits as a new copy before leaving?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'discard'), child: Text(tr('Discard'))),
          TextButton(onPressed: () => Navigator.pop(ctx, 'stay'), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: Text(tr('Save'))),
        ],
      ),
    );
    if (r == 'save') { await _save(); return false; }
    return r == 'discard';
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  // ══════════════════════════════════════════════════════════════════
  // UI
  // ══════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && mounted) Navigator.of(this.context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () async {
              if (await _confirmLeave() && mounted) Navigator.of(this.context).pop();
            },
          ),
          titleSpacing: 0,
          // Tap the title to rename the saved copy (Martin 2026-11-05: "je ne peux pas modifier le titre").
          title: InkWell(key: const Key('editor-title'), onTap: _busy ? null : _rename, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(_saveName, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
              const SizedBox(width: 4),
              Icon(Icons.edit_rounded, size: 14, color: _gold.withValues(alpha: 0.8), semanticLabel: tr('Rename')),
            ]),
            Text(_pageCount > 0 ? tr('Editing · page {page} of {count}', {'page': _page, 'count': _pageCount}) : tr('Editing'),
              style: TextStyle(fontSize: 11, color: _gold.withValues(alpha: 0.8))),
          ])),
          actions: [
            IconButton(
              icon: const Icon(Icons.undo_rounded),
              tooltip: tr('Undo'),
              onPressed: _undo.isEmpty || _busy ? null : _undoLast,
            ),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: FilledButton.icon(
                onPressed: _busy || _bytes == null ? null : _save,
                icon: _busy
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                    : const Icon(Icons.save_rounded, size: 18),
                label: Text(tr('Save')),
              ),
            ),
          ],
        ),
        body: Column(children: [
          Expanded(child: _buildViewer()),
          if (_markup != PdfAnnotationMode.none) _markupHint(),
          _toolPanel(),
        ]),
      ),
    );
  }

  Widget _buildViewer() {
    if (_error != null) {
      return Center(child: Text(_error!, textAlign: TextAlign.center));
    }
    if (_bytes == null) {
      return const Center(child: CircularProgressIndicator(color: _gold));
    }
    if (_viewCopyVersion != _version || _viewCopy == null) {
      _viewCopy = pdfJsCopy(_bytes!);
      _viewCopyVersion = _version;
    }
    return SfPdfViewer.memory(
      _viewCopy!,
      key: ValueKey(_version),
      controller: _controller,
      pageSpacing: 4,
      maxZoomLevel: 5, // pinch and double-tap zoom, required in every app
      enableDoubleTapZooming: true,
      onDocumentLoaded: (d) {
        setState(() => _pageCount = d.document.pages.count);
        if (_page > 1 && _page <= _pageCount) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _controller.jumpToPage(_page));
        }
      },
      onPageChanged: (d) => setState(() => _page = d.newPageNumber),
      onFormFieldValueChanged: (_) {
        if (!_dirty) setState(() => _dirty = true);
      },
      onDocumentLoadFailed: (d) => setState(() => _error = d.description),
    );
  }

  Widget _markupHint() {
    final name = _markup == PdfAnnotationMode.highlight ? tr('Highlight')
        : _markup == PdfAnnotationMode.underline ? tr('Underline') : tr('Strikethrough');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: _gold.withValues(alpha: 0.12),
      child: Text(tr('{name} on — drag across text. Tap {name} again to stop.', {'name': name}),
        style: TextStyle(fontSize: 12, color: _gold.withValues(alpha: 0.95))),
    );
  }

  Widget _toolPanel() {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.darkSurface,
        border: Border(top: BorderSide(color: AppTheme.darkBorder.withValues(alpha: 0.6))),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 82,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            children: [
              _tool(Icons.border_color_rounded, tr('Highlight'),
                  active: _markup == PdfAnnotationMode.highlight,
                  onTap: () => _setMarkup(PdfAnnotationMode.highlight)),
              _tool(Icons.format_underlined_rounded, tr('Underline'),
                  active: _markup == PdfAnnotationMode.underline,
                  onTap: () => _setMarkup(PdfAnnotationMode.underline)),
              _tool(Icons.strikethrough_s_rounded, tr('Strike'),
                  active: _markup == PdfAnnotationMode.strikethrough,
                  onTap: () => _setMarkup(PdfAnnotationMode.strikethrough)),
              _divider(),
              _tool(Icons.edit_rounded, tr('Draw'), onTap: () => _openCanvas(CanvasTool.pen)),
              _tool(Icons.text_fields_rounded, tr('Text'), onTap: () => _openCanvas(CanvasTool.text)),
              _tool(Icons.image_rounded, tr('Image'), onTap: () => _openCanvas(CanvasTool.image)),
              _tool(Icons.approval_rounded, tr('Stamp'), onTap: () => _openCanvas(CanvasTool.stamp)),
              _tool(Icons.draw_rounded, tr('Sign'), onTap: () => _openCanvas(CanvasTool.signature)),
              _tool(Icons.sticky_note_2_rounded, tr('Note'), onTap: () => _openCanvas(CanvasTool.note)),
              _tool(Icons.find_replace_rounded, tr('Replace'), onTap: () => _openCanvas(CanvasTool.replace)),
              _divider(),
              _tool(Icons.auto_awesome_motion_rounded, tr('Pages'), onTap: _openPages),
              _tool(Icons.assignment_rounded, tr('Forms'), onTap: () =>
                  _snack(tr('Tap any form field in the document to fill it. Tap Save when done.'))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tool(IconData icon, String label, {required VoidCallback onTap, bool active = false}) {
    return GestureDetector(
      onTap: _busy ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 68,
        margin: const EdgeInsets.only(right: 4),
        decoration: BoxDecoration(
          color: active ? _gold.withValues(alpha: 0.16) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: active ? _gold : Colors.transparent, width: 1.2),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 22, color: active ? _gold : Colors.white.withValues(alpha: 0.7)),
          const SizedBox(height: 4),
          Text(label, style: TextStyle(
            fontSize: 11,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? _gold : Colors.white.withValues(alpha: 0.6))),
        ]),
      ),
    );
  }

  Widget _divider() => Container(
        width: 1, margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        color: AppTheme.darkBorder);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
