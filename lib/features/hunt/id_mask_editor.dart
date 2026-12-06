// Guided redaction box editor for ID scans: drag/resize a box over the image (or
// use the sliders) and store it as a fractional MaskRegion via hunt.updateIdDoc.
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/passport/passport_watermark_service.dart';
import '../../state/app_scope.dart';
import '../../state/hunt_controller.dart';

/// ID-1 card shape (85.6 x 54 mm). Limitation: the scan is stretched to this shape
/// so mask fractions map 1:1 onto the real image; read the image size for an
/// undistorted preview if users upload non-card photos.
const _cardAspect = 85.6 / 54;

/// Every box that will be burned into [doc] (custom boxes + the Aadhaar default).
List<MaskRegion> effectiveMasks(StoredIdDoc doc) => [
      ...doc.maskRegions,
      if (doc.maskAadhaar && doc.type == IdDocumentType.aadhaar) MaskRegion.aadhaarFirst8Default,
    ];

/// The scan with black boxes where the PDF will redact; optionally one editable box.
class MaskedIdPreview extends StatelessWidget {
  const MaskedIdPreview({super.key, required this.bytes, required this.regions, this.editable, this.onChanged});
  final Uint8List? bytes;

  /// Fixed boxes, drawn solid black.
  final List<MaskRegion> regions;

  /// Box the user drags (body) and resizes (corner handle).
  final MaskRegion? editable;
  final ValueChanged<MaskRegion>? onChanged;

  @override
  Widget build(BuildContext context) {
    final b = bytes;
    return AspectRatio(
      aspectRatio: _cardAspect,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth, h = c.maxHeight;
          Rect rect(MaskRegion r) => Rect.fromLTWH(r.left * w, r.top * h, r.width * w, r.height * h);
          final e = editable;
          return Stack(children: [
            Positioned.fill(
              child: b == null
                  ? const ColoredBox(color: Colors.black12, child: Icon(Icons.broken_image_outlined))
                  : Image.memory(b, fit: BoxFit.fill, gaplessPlayback: true),
            ),
            for (final r in regions) Positioned.fromRect(rect: rect(r), child: const ColoredBox(color: Colors.black)),
            if (e != null && onChanged != null) ..._editableBox(context, rect(e), e, w, h),
          ]);
        }),
      ),
    );
  }

  List<Widget> _editableBox(BuildContext context, Rect r, MaskRegion e, double w, double h) {
    final primary = Theme.of(context).colorScheme.primary;
    void move(DragUpdateDetails d) => onChanged!(MaskRegion(
          left: (e.left + d.delta.dx / w).clamp(0.0, 1 - e.width),
          top: (e.top + d.delta.dy / h).clamp(0.0, 1 - e.height),
          width: e.width,
          height: e.height,
        ));
    void resize(DragUpdateDetails d) => onChanged!(MaskRegion(
          left: e.left,
          top: e.top,
          width: (e.width + d.delta.dx / w).clamp(0.05, 1.0),
          height: (e.height + d.delta.dy / h).clamp(0.05, 1.0),
        ));
    return [
      Positioned.fromRect(
        rect: r,
        child: GestureDetector(
          onPanUpdate: move,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.75),
              border: Border.all(color: primary, width: 2),
            ),
          ),
        ),
      ),
      Positioned(
        left: r.right - 12,
        top: r.bottom - 12,
        child: GestureDetector(
          onPanUpdate: resize,
          child: Semantics(
            label: 'Resize mask box',
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(color: primary, shape: BoxShape.circle),
              child: const Icon(Icons.open_in_full_rounded, size: 14, color: Colors.white),
            ),
          ),
        ),
      ),
    ];
  }
}

/// Opens the editor and saves the result to the controller.
Future<void> showMaskEditor(BuildContext context, StoredIdDoc doc, Uint8List bytes) async {
  final hunt = AppScope.of(context).hunt;
  final edited = await showDialog<StoredIdDoc>(context: context, builder: (_) => _MaskEditorDialog(doc: doc, bytes: bytes));
  if (edited != null) await hunt.updateIdDoc(edited);
}

class _MaskEditorDialog extends StatefulWidget {
  const _MaskEditorDialog({required this.doc, required this.bytes});
  final StoredIdDoc doc;
  final Uint8List bytes;

  @override
  State<_MaskEditorDialog> createState() => _MaskEditorDialogState();
}

class _MaskEditorDialogState extends State<_MaskEditorDialog> {
  bool get _aadhaar => widget.doc.type == IdDocumentType.aadhaar;
  late bool _maskAadhaar = widget.doc.maskAadhaar;

  /// Starts on the guided Aadhaar number position, else a generic box.
  late MaskRegion _box = widget.doc.maskRegions.firstOrNull ??
      (_aadhaar ? MaskRegion.aadhaarFirst8Default : MaskRegion(left: 0.1, top: 0.4, width: 0.4, height: 0.15));

  Widget _slider(String label, double value, MaskRegion Function(double v) next) => Row(children: [
        SizedBox(width: 56, child: Text(label)),
        Expanded(
          child: Slider(
            value: value.clamp(0.0, 1.0),
            label: '${(value * 100).round()}%',
            semanticFormatterCallback: (v) => '$label ${(v * 100).round()} percent',
            onChanged: (v) => setState(() => _box = next(v)),
          ),
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    final b = _box;
    final t = Theme.of(context).textTheme;
    return AlertDialog(
      title: const Text('Adjust mask'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
              _aadhaar
                  ? 'Drag the outlined box over the first 8 digits of the Aadhaar number (drag the corner to resize). '
                      'If the standard box misses the number on your card, turn it off below.'
                  : 'Drag the outlined box over anything you do not want to share (drag the corner to resize).',
              style: t.bodySmall,
            ),
            const SizedBox(height: 8),
            MaskedIdPreview(
              bytes: widget.bytes,
              regions: [if (_aadhaar && _maskAadhaar) MaskRegion.aadhaarFirst8Default],
              editable: b,
              onChanged: (r) => setState(() => _box = r),
            ),
            const SizedBox(height: 8),
            _slider('Left', b.left, (v) => MaskRegion(left: v, top: b.top, width: b.width, height: b.height)),
            _slider('Top', b.top, (v) => MaskRegion(left: b.left, top: v, width: b.width, height: b.height)),
            _slider('Width', b.width, (v) => MaskRegion(left: b.left, top: b.top, width: v, height: b.height)),
            _slider('Height', b.height, (v) => MaskRegion(left: b.left, top: b.top, width: b.width, height: v)),
            if (_aadhaar)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Also apply the standard first-8-digits box'),
                value: _maskAadhaar,
                onChanged: (v) => setState(() => _maskAadhaar = v),
              ),
            Text('Black boxes are burned into the image pixels when the pack is generated.', style: t.bodySmall),
          ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () =>
              Navigator.pop(context, widget.doc.copyWith(maskRegions: const [], maskAadhaar: _maskAadhaar)),
          child: const Text('Remove box'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, widget.doc.copyWith(maskRegions: [b], maskAadhaar: _maskAadhaar)),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
