import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

void main() => runApp(const SaberApp());

class SaberApp extends StatefulWidget {
  const SaberApp({super.key});
  @override
  State<SaberApp> createState() => _SaberAppState();
}

class _SaberAppState extends State<SaberApp> {
  bool dark = false;
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Saber',
      debugShowCheckedModeBanner: false,
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF00639B), brightness: Brightness.light),
      darkTheme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF00639B), brightness: Brightness.dark),
      home: HomeScreen(dark: dark, onToggleTheme: () => setState(() => dark = !dark)),
    );
  }
}

class Stroke {
  String type; // pen, hl, line
  int color;
  double size;
  List<Offset> pts;
  List<double> widths;
  bool selected;
  Stroke({required this.type, required this.color, required this.size, required this.pts, required this.widths, this.selected = false});
  Map<String, dynamic> toJson() => {'type': type, 'color': color, 'size': size, 'pts': pts.map((p) => [p.dx, p.dy]).toList(), 'widths': widths};
  factory Stroke.fromJson(Map<String, dynamic> j) => Stroke(
    type: j['type'], color: j['color'], size: (j['size'] as num).toDouble(),
    pts: (j['pts'] as List).map((p) => Offset((p[0] as num).toDouble(), (p[1] as num).toDouble())).toList(),
    widths: (j['widths'] as List).map((w) => (w as num).toDouble()).toList(),
  );
}

class NotePage {
  String style; // white-lined, white-plain, dark-lined, dark-plain, pdf
  String? bgBase64;
  List<Stroke> strokes;
  NotePage({required this.style, this.bgBase64, required this.strokes});
  Map<String, dynamic> toJson() => {'style': style, 'bg': bgBase64, 'strokes': strokes.map((s) => s.toJson()).toList()};
  factory NotePage.fromJson(Map<String, dynamic> j) => NotePage(
    style: j['style'] ?? 'white-lined', bgBase64: j['bg'],
    strokes: (j['strokes'] as List? ?? []).map((s) => Stroke.fromJson(s)).toList(),
  );
}

class NoteDoc {
  String id, title, folder;
  List<NotePage> pages;
  NoteDoc({required this.id, required this.title, required this.folder, required this.pages});
  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'folder': folder, 'pages': pages.map((p) => p.toJson()).toList()};
  factory NoteDoc.fromJson(Map<String, dynamic> j) => NoteDoc(
    id: j['id'], title: j['title'], folder: j['folder'] ?? 'Início',
    pages: (j['pages'] as List).map((p) => NotePage.fromJson(p)).toList(),
  );
}
class HomeScreen extends StatefulWidget {
  final bool dark;
  final VoidCallback onToggleTheme;
  const HomeScreen({super.key, required this.dark, required this.onToggleTheme});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<String> folders = ['Início'];
  String currentFolder = 'Início';
  List<NoteDoc> notes = [];

  @override
  void initState() { super.initState(); _load(); }

  Future<File> _dbFile() async => File('${(await getApplicationDocumentsDirectory()).path}/saber_db.json');

  Future<void> _load() async {
    final f = await _dbFile();
    if (await f.exists()) {
      final d = jsonDecode(await f.readAsString());
      setState(() {
        folders = List<String>.from(d['folders'] ?? ['Início']);
        notes = (d['notes'] as List? ?? []).map((n) => NoteDoc.fromJson(n)).toList();
      });
    } else {
      notes = [NoteDoc(id: '1', title: 'Caderno 1', folder: 'Início', pages: [NotePage(style: 'white-lined', strokes: [])])];
      _save();
    }
  }

  Future<void> _save() async {
    final f = await _dbFile();
    await f.writeAsString(jsonEncode({'folders': folders, 'notes': notes.map((n) => n.toJson()).toList()}));
  }

  Future<void> _backupDrive() async {
    final f = await _dbFile();
    await _save();
    await Share.shareXFiles([XFile(f.path)], text: 'Backup Meu Saber - Salvar no Google Drive');
  }

  Future<void> _restoreDrive() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.any);
    if (res != null && res.files.single.path != null) {
      final txt = await File(res.files.single.path!).readAsString();
      final d = jsonDecode(txt);
      setState(() {
        folders = List<String>.from(d['folders'] ?? ['Início']);
        notes = (d['notes'] as List).map((n) => NoteDoc.fromJson(n)).toList();
      });
      await _save();
    }
  }

  Future<void> _importPdf() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
    if (res == null || res.files.single.path == null) return;
    final bytes = await File(res.files.single.path!).readAsBytes();
    final pages = <NotePage>[];
    await for (final page in Printing.raster(bytes, dpi: 130)) {
      final png = await page.toPng();
      pages.add(NotePage(style: 'pdf', bgBase64: base64Encode(png), strokes: []));
    }
    if (pages.isEmpty) return;
    final doc = NoteDoc(id: '${DateTime.now().millisecondsSinceEpoch}', title: res.files.single.name.replaceAll('.pdf', ''), folder: currentFolder, pages: pages);
    setState(() => notes.add(doc));
    await _save();
    if (mounted) _open(doc);
  }

  void _open(NoteDoc doc) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => EditorScreen(doc: doc, onSave: _save)));
    setState(() {});
  }

  void _newDialog(bool isFolder) {
    final c = TextEditingController();
    showDialog(context: context, builder: (_) => AlertDialog(
      title: Text(isFolder ? 'Nova Pasta' : 'Nova Nota'),
      content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(hintText: 'Nome...')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: () {
          if (c.text.trim().isEmpty) return;
          Navigator.pop(context);
          if (isFolder) {
            setState(() { folders.add(c.text.trim()); currentFolder = c.text.trim(); });
            _save();
          } else {
            final doc = NoteDoc(id: '${DateTime.now().millisecondsSinceEpoch}', title: c.text.trim(), folder: currentFolder, pages: [NotePage(style: widget.dark ? 'dark-lined' : 'white-lined', strokes: [])]);
            setState(() => notes.add(doc));
            _save();
            _open(doc);
          }
        }, child: const Text('Criar')),
      ],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final list = notes.where((n) => n.folder == currentFolder).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [Icon(Icons.edit_note, size: 28), SizedBox(width: 8), Text('Saber', style: TextStyle(fontWeight: FontWeight.bold))]),
        actions: [
          IconButton(icon: const Icon(Icons.cloud_upload_outlined), tooltip: 'Salvar no Drive', onPressed: _backupDrive),
          IconButton(icon: const Icon(Icons.cloud_download_outlined), tooltip: 'Restaurar do Drive', onPressed: _restoreDrive),
          IconButton(icon: Icon(widget.dark ? Icons.light_mode : Icons.dark_mode), onPressed: widget.onToggleTheme),
        ],
      ),
      body: Column(children: [
        SizedBox(height: 46, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 14), children: folders.map((f) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(label: Text(f), selected: f == currentFolder, onSelected: (_) => setState(() => currentFolder = f)),
        )).toList())),
        Expanded(child: GridView.builder(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 90),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 190, childAspectRatio: 0.78, crossAxisSpacing: 14, mainAxisSpacing: 14),
          itemCount: list.length,
          itemBuilder: (_, i) {
            final n = list[i];
            final dk = n.pages.first.style.startsWith('dark');
            return GestureDetector(
              onTap: () => _open(n),
              onLongPress: () { setState(() => notes.remove(n)); _save(); },
              child: Card(clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Container(width: double.infinity, color: dk ? const Color(0xFF18181C) : Colors.white, child: Icon(Icons.description_outlined, size: 42, color: dk ? Colors.white38 : Colors.black26))),
                Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(n.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('${n.pages.length} pág.', style: Theme.of(context).textTheme.bodySmall),
                ])),
              ])),
            );
          },
        )),
      ]),
      floatingActionButton: Wrap(spacing: 8, children: [
        FloatingActionButton.small(heroTag: 'f', onPressed: () => _newDialog(true), child: const Icon(Icons.create_new_folder)),
        FloatingActionButton.small(heroTag: 'p', onPressed: _importPdf, child: const Icon(Icons.picture_as_pdf)),
        FloatingActionButton.extended(heroTag: 'n', onPressed: () => _newDialog(false), icon: const Icon(Icons.add), label: const Text('Nota')),
      ]),
    );
  }
}
class EditorScreen extends StatefulWidget {
  final NoteDoc doc;
  final Future<void> Function() onSave;
  const EditorScreen({super.key, required this.doc, required this.onSave});
  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  String tool = 'pen'; // pen, hl, line, lasso, era
  Color penColor = const Color(0xFF111111);
  Color hlColor = const Color(0xFFFFFF00);
  double size = 3.5;
  final penCols = [const Color(0xFF111111), Colors.white, const Color(0xFF00639B), const Color(0xFFD32F2F), const Color(0xFF2E7D32), const Color(0xFF7B1FA2), const Color(0xFFEF6C00)];
  final hlCols = [const Color(0xFFFFFF00), const Color(0xFF00FF55), const Color(0xFF00F0FF), const Color(0xFFFF00CC), const Color(0xFFFF6600), const Color(0xFFCCFF00)];
  final Map<int, Uint8List> _imgCache = {};

  Uint8List? _getImg(int idx, String? b64) {
    if (b64 == null) return null;
    return _imgCache.putIfAbsent(idx, () => base64Decode(b64));
  }

  Future<void> _exportPdf() async {
    final pdf = pw.Document();
    for (int i = 0; i < widget.doc.pages.length; i++) {
      final pg = widget.doc.pages[i];
      final bgBytes = _getImg(i, pg.bgBase64);
      pdf.addPage(pw.Page(pageFormat: PdfPageFormat.a4, margin: pw.EdgeInsets.zero, build: (_) => pw.Stack(children: [
        if (bgBytes != null) pw.Positioned.fill(child: pw.Image(pw.MemoryImage(bgBytes), fit: pw.BoxFit.contain)),
        pw.Positioned.fill(child: pw.CustomPaint(painter: (canvas, sz) {
          for (final s in pg.strokes) {
            if (s.pts.length < 2) continue;
            canvas.setStrokeColor(PdfColor.fromInt(s.color));
            canvas.setLineWidth(s.type == 'pen' ? s.size * 0.7 : s.size * 3.5);
            canvas.moveTo(s.pts.first.dx * (sz.x / 794), sz.y - s.pts.first.dy * (sz.y / 1123));
            for (final p in s.pts.skip(1)) {
              canvas.lineTo(p.dx * (sz.x / 794), sz.y - p.dy * (sz.y / 1123));
            }
            canvas.strokePath();
          }
        })),
      ])));
    }
    await Printing.sharePdf(bytes: await pdf.save(), filename: '${widget.doc.title}.pdf');
  }

  @override
  Widget build(BuildContext context) {
    final isHl = tool == 'hl' || tool == 'line';
    final cols = isHl ? hlCols : penCols;
    final curCol = isHl ? hlColor : penColor;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.doc.title),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.layers_outlined),
            onSelected: (v) { setState(() { for (final p in widget.doc.pages) { if (p.style != 'pdf') p.style = v; } }); widget.onSave(); },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'white-lined', child: Text('Branca Pautada')),
              PopupMenuItem(value: 'white-plain', child: Text('Branca Lisa')),
              PopupMenuItem(value: 'dark-lined', child: Text('Escura Pautada')),
              PopupMenuItem(value: 'dark-plain', child: Text('Escura Lisa')),
            ],
          ),
          IconButton(icon: const Icon(Icons.undo), onPressed: () {
            for (int i = widget.doc.pages.length - 1; i >= 0; i--) {
              if (widget.doc.pages[i].strokes.isNotEmpty) { setState(() => widget.doc.pages[i].strokes.removeLast()); widget.onSave(); break; }
            }
          }),
          IconButton(icon: const Icon(Icons.picture_as_pdf), onPressed: _exportPdf),
        ],
      ),
      body: Stack(children: [
        InteractiveViewer(
          minScale: 0.6, maxScale: 4.0, panEnabled: true, scaleEnabled: true,
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 110),
            itemCount: widget.doc.pages.length,
            itemBuilder: (_, idx) => Column(children: [
              PageCanvas(
                page: widget.doc.pages[idx], bgBytes: _getImg(idx, widget.doc.pages[idx].bgBase64),
                tool: tool, color: curCol, size: size, onChanged: widget.onSave,
              ),
              Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text('Página ${idx + 1}  ', style: Theme.of(context).textTheme.bodySmall),
                ActionChip(label: const Text('+ Folha abaixo'), onPressed: () {
                  setState(() => widget.doc.pages.insert(idx + 1, NotePage(style: 'white-lined', strokes: [])));
                  widget.onSave();
                }),
              ])),
            ]),
          ),
        ),
        Positioned(bottom: 16, left: 12, right: 12, child: Center(child: Card(
          elevation: 6, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          child: SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4), child: Row(children: [
            _tBtn(Icons.edit, 'pen'), _tBtn(Icons.border_color, 'hl'), _tBtn(Icons.horizontal_rule, 'line'),
            _tBtn(Icons.gesture, 'lasso'), _tBtn(Icons.cleaning_services, 'era'),
            const SizedBox(width: 8),
            ...cols.map((c) => GestureDetector(
              onTap: () => setState(() { if (isHl) hlColor = c; else penColor = c; }),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 4), width: 22, height: 22,
                decoration: BoxDecoration(
                  color: c, shape: isHl ? BoxShape.rectangle : BoxShape.circle,
                  border: Border.all(color: c == curCol ? Theme.of(context).colorScheme.primary : Colors.grey, width: c == curCol ? 2.5 : 1),
                ),
              ),
            )),
            const SizedBox(width: 8),
            TextButton(onPressed: () => setState(() => size = size == 2 ? 3.5 : (size == 3.5 ? 6 : 2)), child: Text('${size.toInt()}px')),
          ])),
        ))),
      ]),
    );
  }

  Widget _tBtn(IconData ic, String id) => IconButton(
    icon: Icon(ic, color: tool == id ? Theme.of(context).colorScheme.primary : null),
    style: tool == id ? IconButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.primaryContainer) : null,
    onPressed: () => setState(() => tool = id),
  );
}
class PageCanvas extends StatefulWidget {
  final NotePage page;
  final Uint8List? bgBytes;
  final String tool;
  final Color color;
  final double size;
  final Future<void> Function() onChanged;
  const PageCanvas({super.key, required this.page, this.bgBytes, required this.tool, required this.color, required this.size, required this.onChanged});
  @override
  State<PageCanvas> createState() => _PageCanvasState();
}

class _PageCanvasState extends State<PageCanvas> {
  Stroke? cur;
  List<Offset> lasso = [];
  Offset? dragStart;

  Offset _toVirtual(Offset local, double w) {
    final s = 794.0 / w;
    return Offset(local.dx * s, local.dy * s);
  }

  bool _inPoly(Offset pt, List<Offset> vs) {
    bool inside = false;
    for (int i = 0, j = vs.length - 1; i < vs.length; j = i++) {
      if (((vs[i].dy > pt.dy) != (vs[j].dy > pt.dy)) && (pt.dx < (vs[j].dx - vs[i].dx) * (pt.dy - vs[i].dy) / (vs[j].dy - vs[i].dy) + vs[i].dx)) inside = !inside;
    }
    return inside;
  }

  void _erase(Offset p) {
    final before = widget.page.strokes.length;
    widget.page.strokes.removeWhere((s) => s.pts.any((pt) => (pt - p).distance < 18));
    if (widget.page.strokes.length != before) { setState(() {}); widget.onChanged(); }
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 794 / 1123,
      child: LayoutBuilder(builder: (_, box) {
        final w = box.maxWidth;
        return Listener(
          onPointerDown: (e) {
            final p = _toVirtual(e.localPosition, w);
            if (widget.tool == 'lasso') {
              final sels = widget.page.strokes.where((s) => s.selected).toList();
              if (sels.isNotEmpty && sels.any((s) => s.pts.any((pt) => (pt - p).distance < 35))) {
                dragStart = p;
              } else {
                for (final s in widget.page.strokes) { s.selected = false; }
                setState(() => lasso = [p]);
              }
              return;
            }
            for (final s in widget.page.strokes) { s.selected = false; }
            if (widget.tool == 'era') { _erase(p); return; }
            setState(() => cur = Stroke(type: widget.tool, color: widget.color.value, size: widget.size, pts: [p], widths: [widget.size]));
          },
          onPointerMove: (e) {
            final p = _toVirtual(e.localPosition, w);
            if (widget.tool == 'lasso') {
              if (dragStart != null) {
                final d = p - dragStart!;
                setState(() {
                  for (final s in widget.page.strokes.where((s) => s.selected)) {
                    for (int i = 0; i < s.pts.length; i++) { s.pts[i] += d; }
                  }
                  dragStart = p;
                });
              } else if (lasso.isNotEmpty) {
                setState(() => lasso.add(p));
              }
              return;
            }
            if (widget.tool == 'era') { _erase(p); return; }
            if (cur == null) return;
            setState(() {
              if (widget.tool == 'line') {
                final y = (p.dy - cur!.pts.first.dy).abs() < 14 ? cur!.pts.first.dy : p.dy;
                cur!.pts = [cur!.pts.first, Offset(p.dx, y)];
              } else {
                final dist = (p - cur!.pts.last).distance;
                final f = e.pressure > 0 && e.pressure != 1.0 ? e.pressure * 1.7 : (1.3 - dist * 0.025).clamp(0.55, 1.45);
                cur!.pts.add(p);
                cur!.widths.add(widget.tool == 'pen' ? widget.size * f : widget.size);
              }
            });
          },
          onPointerUp: (_) {
            if (widget.tool == 'lasso') {
              if (dragStart != null) { dragStart = null; widget.onChanged(); }
              else if (lasso.length > 2) {
                setState(() {
                  for (final s in widget.page.strokes) { s.selected = s.pts.any((pt) => _inPoly(pt, lasso)); }
                  lasso = [];
                });
              }
              return;
            }
            if (cur != null) {
              setState(() { widget.page.strokes.add(cur!); cur = null; });
              widget.onChanged();
            }
          },
          child: Container(
            decoration: BoxDecoration(boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 10)]),
            child: Stack(fit: StackFit.expand, children: [
              if (widget.bgBytes != null) Image.memory(widget.bgBytes!, fit: BoxFit.contain),
              CustomPaint(painter: _BoardPainter(page: widget.page, cur: cur, lasso: lasso)),
            ]),
          ),
        );
      }),
    );
  }
}

class _BoardPainter extends CustomPainter {
  final NotePage page;
  final Stroke? cur;
  final List<Offset> lasso;
  _BoardPainter({required this.page, this.cur, required this.lasso});

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 794.0;
    canvas.scale(sx, sx);
    if (page.style != 'pdf') {
      final dk = page.style.startsWith('dark');
      canvas.drawRect(const Rect.fromLTWH(0, 0, 794, 1123), Paint()..color = dk ? const Color(0xFF18181C) : Colors.white);
      if (page.style.endsWith('lined')) {
        final lp = Paint()..color = dk ? const Color(0xFF2E2E3A) : const Color(0xFFCFE2F3)..strokeWidth = 1;
        for (double y = 85; y < 1088; y += 35) { canvas.drawLine(Offset(0, y), Offset(794, y), lp); }
        canvas.drawLine(const Offset(72, 0), const Offset(72, 1123), Paint()..color = dk ? const Color(0xFF5C2B2B) : const Color(0xFFF4CCCC)..strokeWidth = 1);
      }
    }
    void drawS(Stroke s) {
      if (s.pts.isEmpty) return;
      final isHl = s.type == 'hl' || s.type == 'line';
      final p = Paint()
        ..color = isHl ? Color(s.color).withOpacity(0.42) : Color(s.color)
        ..strokeCap = isHl ? StrokeCap.butt : StrokeCap.round
        ..strokeJoin = isHl ? StrokeJoin.miter : StrokeJoin.round
        ..style = PaintingStyle.stroke;
      if (isHl) {
        p.strokeWidth = s.size * 5;
        final path = Path()..moveTo(s.pts.first.dx, s.pts.first.dy);
        for (final pt in s.pts.skip(1)) { path.lineTo(pt.dx, pt.dy); }
        canvas.drawPath(path, p);
      } else {
        for (int i = 1; i < s.pts.length; i++) {
          p.strokeWidth = i < s.widths.length ? s.widths[i] : s.size;
          canvas.drawLine(s.pts[i - 1], s.pts[i], p);
        }
      }
      if (s.selected) {
        double x1 = 1e9, y1 = 1e9, x2 = -1e9, y2 = -1e9;
        for (final pt in s.pts) { x1 = min(x1, pt.dx); y1 = min(y1, pt.dy); x2 = max(x2, pt.dx); y2 = max(y2, pt.dy); }
        canvas.drawRect(Rect.fromLTRB(x1 - 5, y1 - 5, x2 + 5, y2 + 5), Paint()..color = const Color(0xFF00639B)..style = PaintingStyle.stroke..strokeWidth = 1.5);
      }
    }
    for (final s in page.strokes.where((s) => s.type == 'hl' || s.type == 'line')) { drawS(s); }
    for (final s in page.strokes.where((s) => s.type == 'pen')) { drawS(s); }
    if (cur != null) drawS(cur!);
    if (lasso.length > 1) {
      final path = Path()..moveTo(lasso.first.dx, lasso.first.dy);
      for (final pt in lasso.skip(1)) { path.lineTo(pt.dx, pt.dy); }
      canvas.drawPath(path, Paint()..color = const Color(0xFF00639B)..style = PaintingStyle.stroke..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
