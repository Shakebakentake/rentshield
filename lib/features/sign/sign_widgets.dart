// Small building blocks shared by the Sign stage sections.
import 'package:flutter/material.dart';

import '../../core/common/lease_terms.dart';
import '../../core/sign/verification_and_clause_engine.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../ui/widgets.dart';

/// Engine risk level -> UI traffic light.
extension RiskLight on RiskLevel {
  TrafficLight get light => switch (this) {
        RiskLevel.red => TrafficLight.red,
        RiskLevel.amber => TrafficLight.amber,
        RiskLevel.green => TrafficLight.green,
      };
}

/// "3" for 3.0, "2.5" otherwise.
String plainNum(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

/// Digits-only landlord phone from the active lease, else the draft (null when blank).
String? landlordPhoneDigits(AppState app) {
  final digits = (app.tenancy.lease?.landlordPhone ?? app.sign.draft.landlordPhone ?? '').replaceAll(RegExp(r'\D'), '');
  return digits.isEmpty ? null : digits;
}

/// Text field bound to controller state. Outside changes are adopted only while the
/// field is unfocused, so typing is never interrupted by the rebuild it causes.
class SyncedField extends StatefulWidget {
  const SyncedField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint,
    this.helper,
    this.minLines,
    this.maxLines = 1,
    this.keyboardType,
    this.capitalization = TextCapitalization.none,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final String? hint;
  final String? helper;
  final int? minLines;
  final int? maxLines;
  final TextInputType? keyboardType;
  final TextCapitalization capitalization;

  @override
  State<SyncedField> createState() => _SyncedFieldState();
}

class _SyncedFieldState extends State<SyncedField> {
  late final _controller = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  @override
  void didUpdateWidget(covariant SyncedField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus && _controller.text != widget.value) _controller.text = widget.value;
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _controller,
        focusNode: _focus,
        minLines: widget.minLines,
        maxLines: widget.maxLines,
        keyboardType: widget.keyboardType ?? (widget.maxLines == 1 ? null : TextInputType.multiline),
        textCapitalization: widget.capitalization,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
          helperText: widget.helper,
          helperMaxLines: 3,
          alignLabelWithHint: widget.maxLines != 1,
        ),
        onChanged: widget.onChanged,
      );
}

/// Two columns on wide layouts, one stacked column on phones.
class TwoColumn extends StatelessWidget {
  const TwoColumn({super.key, required this.left, required this.right, this.spacing = 16});
  final List<Widget> left;
  final List<Widget> right;
  final double spacing;

  Widget _column(List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: spacing), children[i]],
      ]);

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        if (box.maxWidth < 880) return _column([...left, ...right]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _column(left)),
          SizedBox(width: spacing),
          Expanded(child: _column(right)),
        ]);
      });
}

/// Icon + title + detail row coloured by a traffic light.
class RiskRow extends StatelessWidget {
  const RiskRow({super.key, required this.level, required this.title, required this.detail});
  final TrafficLight level;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(level.icon, size: 20, color: level.color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
            if (detail.isNotEmpty) Text(detail, style: t.bodySmall),
          ]),
        ),
      ]),
    );
  }
}

/// Quoted evidence/snippet from a document or chat.
class QuoteBlock extends StatelessWidget {
  const QuoteBlock(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(
        color: c.surfaceContainerHighest.withValues(alpha: 0.5),
        border: Border(left: BorderSide(color: c.outline, width: 3)),
      ),
      child: Text('"$text"', style: Theme.of(context).textTheme.bodySmall?.copyWith(fontStyle: FontStyle.italic)),
    );
  }
}

/// Read-only preview of a message the user may send.
class MessagePreview extends StatelessWidget {
  const MessagePreview(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.secondaryContainer.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(12),
        ),
        child: SelectableText(message, style: Theme.of(context).textTheme.bodySmall),
      );
}

/// "Open in WhatsApp" + "Copy" for a prepared message. Nothing is sent automatically.
class MessageActions extends StatelessWidget {
  const MessageActions({super.key, required this.message, this.copyLabel = 'Copy', this.whatsAppLabel = 'Open in WhatsApp'});
  final String message;
  final String copyLabel;
  final String whatsAppLabel;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Wrap(spacing: 8, runSpacing: 8, children: [
      AsyncActionButton(
        label: copyLabel,
        icon: Icons.copy_rounded,
        onPressed: () async {
          await app.services.share.copy(message);
          if (context.mounted) showSnack(context, 'Copied to clipboard.');
        },
      ),
      AsyncActionButton(
        tonal: true,
        label: whatsAppLabel,
        icon: Icons.chat_outlined,
        onPressed: () async {
          final ok = await app.services.share.openWhatsApp(message, phoneDigits: landlordPhoneDigits(app));
          if (!ok && context.mounted) showSnack(context, 'Could not open WhatsApp. Copy the message instead.');
        },
      ),
    ]);
  }
}

/// Lets the user pick the state preset (drives trap scanning, rules checks and the lease).
class StatePresetSelector extends StatelessWidget {
  const StatePresetSelector({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final code = app.sign.stateCode;
    return DropdownButtonFormField<String>(
      key: ValueKey('state_$code'),
      initialValue: code,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'State preset'),
      items: [
        for (final r in app.services.rules.rules)
          DropdownMenuItem(value: r.code, child: Text(r.name, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (c) {
        if (c != null) app.sign.setStateCode(c);
      },
    );
  }
}

/// Capture/upload/paste card for one document kind feeding the Sign engines.
class DocImportCard extends StatelessWidget {
  const DocImportCard({super.key, required this.kind, required this.title, required this.hint});
  final DocKind kind;
  final String title;
  final String hint;

  Future<void> _import(BuildContext context, {required bool camera}) async {
    final app = AppScope.of(context);
    final media = camera ? await app.services.media.pickImage() : await app.services.media.pickDocument();
    if (media == null) return;
    final problem = await app.sign.importDocument(kind, media);
    if (context.mounted) showSnack(context, problem ?? 'Read text from ${media.name}. Check it below.');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final text = AppScope.of(context).sign.docText(kind);
    final has = text.trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: BoxDecoration(
        border: Border.all(color: t.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(has ? Icons.task_alt_rounded : Icons.description_outlined,
              color: has ? TrafficLight.green.color : t.colorScheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: t.textTheme.titleSmall),
              Text(hint, style: t.textTheme.bodySmall),
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          AsyncActionButton(
              tonal: true, label: 'Capture', icon: Icons.photo_camera_outlined, onPressed: () => _import(context, camera: true)),
          AsyncActionButton(
              tonal: true, label: 'Upload', icon: Icons.upload_file_outlined, onPressed: () => _import(context, camera: false)),
        ]),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 12),
          title: Text(has ? 'Edit text (${text.length} chars)' : 'Paste text instead', style: t.textTheme.bodyMedium),
          children: [
            SyncedField(
              label: '$title text',
              value: text,
              minLines: 4,
              maxLines: 12,
              hint: 'Paste or correct the text read from the document',
              onChanged: (v) => AppScope.of(context).sign.setDocText(kind, v),
            ),
          ],
        ),
      ]),
    );
  }
}

/// Key/value rows describing lease terms (used for the locked summary and active lease).
List<Widget> leaseSummaryRows(LeaseTerms d) => [
      KeyValueRow('Flat', d.flatLabel.isEmpty ? '-' : d.flatLabel),
      KeyValueRow('Tenant', d.tenantName.isEmpty ? '-' : d.tenantName),
      KeyValueRow('Landlord', '${d.landlordName.isEmpty ? '-' : d.landlordName}${d.isNri ? ' (NRI)' : ''}'),
      KeyValueRow('Monthly rent', formatInr(d.monthlyRent), emphasize: true),
      if (d.monthlyMaintenance > 0) KeyValueRow('Maintenance', formatInr(d.monthlyMaintenance)),
      KeyValueRow('Security deposit', formatInr(d.securityDeposit)),
      KeyValueRow('Term', '${d.leaseMonths} months, ${formatDate(d.possessionDate)} - ${formatDate(d.endDate)}'),
      KeyValueRow('Lock-in', '${d.lockInMonths} months'),
      KeyValueRow('Notice (tenant / landlord)', '${d.tenantNoticeDays} / ${d.landlordNoticeDays} days'),
      KeyValueRow('Escalation', '${plainNum(d.annualEscalationPct)}% a year'),
      KeyValueRow('Registered', d.registered ? 'Yes' : 'No'),
    ];
