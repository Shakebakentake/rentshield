// Hunt > Passport: the Tenant Passport Vault - renter profile, sharing purpose,
// masked ID scans and the watermarked KYC pack PDF.
import 'package:flutter/material.dart';

import '../../core/passport/passport_watermark_service.dart';
import '../../services/entitlement_service.dart' show Feature;
import '../../state/app_scope.dart';
import '../../state/hunt_controller.dart';
import '../../ui/widgets.dart';
import 'id_mask_editor.dart';

/// Profile + purpose + ID documents -> one watermarked, redacted KYC pack.
class PassportSection extends StatelessWidget {
  const PassportSection({super.key});

  @override
  Widget build(BuildContext context) {
    final hunt = AppScope.of(context).hunt;
    return ListenableBuilder(
      listenable: hunt,
      builder: (context, _) => ResponsiveScroll(children: [
        const _PrivacyNote(),
        const ResponsiveGrid(minTileWidth: 420, maxColumns: 2, children: [_ProfileCard(), _PurposeCard()]),
        ResponsiveGrid(minTileWidth: 420, maxColumns: 2, children: [
          _IdDocsCard(docs: hunt.idDocs),
          _KycPackCard(hunt: hunt),
        ]),
      ]),
    );
  }
}

class _PrivacyNote extends StatelessWidget {
  const _PrivacyNote();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: t.colorScheme.primaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.lock_outline_rounded, color: t.colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Your ID scans stay on this device. Redaction is burned into the pixels (not a removable layer) and '
            'every page carries a watermark naming the flat, recipient and expiry date. Nothing leaves your device '
            'until you share the PDF yourself.',
            style: t.textTheme.bodySmall,
          ),
        ),
      ]),
    );
  }
}

class _ProfileCard extends StatefulWidget {
  const _ProfileCard();

  @override
  State<_ProfileCard> createState() => _ProfileCardState();
}

/// (json key, label, required)
const _profileFields = [
  ('fullName', 'Full name', true),
  ('phone', 'Phone', true),
  ('email', 'Email', false),
  ('employer', 'Employer', false),
  ('designation', 'Designation', false),
  ('currentAddress', 'Current address', false),
  ('permanentAddress', 'Permanent address', false),
  ('monthlyIncomeBand', 'Monthly income band (e.g. Rs 1-1.5 lakh)', false),
  ('emergencyContactName', 'Emergency contact name', false),
  ('emergencyContactPhone', 'Emergency contact phone', false),
];

class _ProfileCardState extends State<_ProfileCard> {
  final _form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _c = () {
    final json = AppScope.of(context).hunt.profile?.toJson() ?? const {};
    return {for (final (k, _, _) in _profileFields) k: TextEditingController(text: json[k] as String? ?? '')};
  }();

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    String? opt(String k) => _c[k]!.text.trim().isEmpty ? null : _c[k]!.text.trim();
    String req(String k) => _c[k]!.text.trim();
    await AppScope.of(context).hunt.setProfile(RenterProfile(
          fullName: req('fullName'),
          phone: req('phone'),
          email: req('email'),
          employer: req('employer'),
          designation: req('designation'),
          currentAddress: req('currentAddress'),
          permanentAddress: opt('permanentAddress'),
          monthlyIncomeBand: opt('monthlyIncomeBand'),
          emergencyContactName: opt('emergencyContactName'),
          emergencyContactPhone: opt('emergencyContactPhone'),
        ));
    if (mounted) showSnack(context, 'Renter profile saved');
  }

  @override
  Widget build(BuildContext context) {
    final saved = AppScope.of(context).hunt.profile != null;
    return SectionCard(
      title: 'Renter profile',
      subtitle: saved ? 'Printed on your Verified Renter Card' : 'Not saved yet - fill in what you want to share',
      icon: Icons.badge_outlined,
      child: Form(
        key: _form,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ResponsiveGrid(minTileWidth: 220, maxColumns: 2, spacing: 12, children: [
            for (final (k, label, required) in _profileFields)
              TextFormField(
                controller: _c[k],
                decoration: InputDecoration(labelText: required ? '$label *' : label),
                keyboardType: k.toLowerCase().contains('phone')
                    ? TextInputType.phone
                    : k == 'email'
                        ? TextInputType.emailAddress
                        : TextInputType.text,
                validator: required ? (v) => v!.trim().isEmpty ? 'Required' : null : null,
              ),
          ]),
          const SizedBox(height: 12),
          Wrap(children: [AsyncActionButton(label: 'Save profile', icon: Icons.save_outlined, onPressed: _save)]),
        ]),
      ),
    );
  }
}

class _PurposeCard extends StatefulWidget {
  const _PurposeCard();

  @override
  State<_PurposeCard> createState() => _PurposeCardState();
}

class _PurposeCardState extends State<_PurposeCard> {
  final _form = GlobalKey<FormState>();
  late final PassportPurpose? _p = AppScope.of(context).hunt.purpose;
  late final _flat = TextEditingController(text: _p?.flatLabel ?? _suggestedFlat());
  late final _recipient = TextEditingController(text: _p?.recipient);
  late DateTime _validUntil = _p?.validUntil ?? _today().add(const Duration(days: 30));

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  String _suggestedFlat() {
    final app = AppScope.of(context);
    return app.tenancy.prefill?.label ?? app.hunt.flats.firstOrNull?.label ?? '';
  }

  @override
  void dispose() {
    _flat.dispose();
    _recipient.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final today = _today();
    final d = await showDatePicker(
      context: context,
      initialDate: _validUntil.isBefore(today) ? today : _validUntil,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      helpText: 'Pack valid until',
    );
    if (d != null) setState(() => _validUntil = d);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    await AppScope.of(context).hunt.setPurpose(
        PassportPurpose(flatLabel: _flat.text.trim(), recipient: _recipient.text.trim(), validUntil: _validUntil));
    if (mounted) showSnack(context, 'Sharing purpose saved');
  }

  @override
  Widget build(BuildContext context) {
    final purpose = AppScope.of(context).hunt.purpose;
    final t = Theme.of(context);
    final expired = _validUntil.isBefore(_today());
    return SectionCard(
      title: 'Sharing purpose',
      subtitle: 'One flat, one recipient, one expiry date',
      icon: Icons.assignment_ind_outlined,
      child: Form(
        key: _form,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextFormField(
            controller: _flat,
            decoration: const InputDecoration(labelText: 'Flat / tower *'),
            validator: (v) => v!.trim().isEmpty ? 'Which flat is this pack for?' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _recipient,
            decoration: const InputDecoration(labelText: 'Recipient * (owner / broker name)'),
            validator: (v) => v!.trim().isEmpty ? 'Who will receive it?' : null,
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event_outlined),
              label: Text('Valid until ${formatDate(_validUntil)}'),
            ),
            if (expired) const SeverityChip(TrafficLight.red, text: 'Expired - pick a new date'),
          ]),
          const SizedBox(height: 12),
          Wrap(children: [AsyncActionButton(label: 'Save purpose', icon: Icons.save_outlined, onPressed: _save)]),
          const SizedBox(height: 12),
          Text('Watermark preview', style: t.textTheme.titleSmall),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: t.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              purpose == null ? 'Save the purpose to preview the watermark.' : watermarkText(purpose),
              style: t.textTheme.bodySmall?.copyWith(fontFamily: 'monospace', fontWeight: FontWeight.w600),
            ),
          ),
        ]),
      ),
    );
  }
}

class _IdDocsCard extends StatelessWidget {
  const _IdDocsCard({required this.docs});
  final List<StoredIdDoc> docs;

  Future<void> _add(BuildContext context, {required bool camera}) async {
    final app = AppScope.of(context);
    final picked = await app.services.media.pickImage(camera: camera);
    if (picked == null || !context.mounted) return;
    final meta = await showDialog<_NewIdMeta>(context: context, builder: (_) => const _NewIdDialog());
    if (meta == null) return;
    final doc = await app.hunt.addIdDoc(
        type: meta.type, label: meta.label, bytes: picked.bytes, maskAadhaar: meta.maskAadhaar);
    if (context.mounted && doc.type == IdDocumentType.aadhaar) {
      showSnack(context, 'Check that the black box covers the first 8 digits - tap "Adjust mask" if not.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final buttons = Wrap(spacing: 8, runSpacing: 8, children: [
      AsyncActionButton(label: 'Scan with camera', icon: Icons.document_scanner_outlined, onPressed: () => _add(context, camera: true)),
      AsyncActionButton(
          label: 'Upload image', icon: Icons.upload_file_outlined, tonal: true, onPressed: () => _add(context, camera: false)),
    ]);
    return SectionCard(
      title: 'ID documents',
      subtitle: 'Aadhaar, PAN, office ID... masked before sharing',
      icon: Icons.perm_identity_rounded,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (docs.isEmpty)
          EmptyHint(
            icon: Icons.credit_card_rounded,
            title: 'No ID documents yet',
            message: 'Add a photo of each ID you are asked for. Aadhaar numbers are masked automatically.',
            action: buttons,
          )
        else ...[
          for (final d in docs) _IdDocTile(doc: d),
          const SizedBox(height: 8),
          buttons,
        ],
      ]),
    );
  }
}

class _IdDocTile extends StatelessWidget {
  const _IdDocTile({required this.doc});
  final StoredIdDoc doc;

  @override
  Widget build(BuildContext context) {
    final hunt = AppScope.of(context).hunt;
    final bytes = hunt.photoBytes(doc.blobId);
    final t = Theme.of(context).textTheme;
    final aadhaar = doc.type == IdDocumentType.aadhaar;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          SizedBox(width: 104, child: MaskedIdPreview(bytes: bytes, regions: effectiveMasks(doc))),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(doc.label, style: t.titleSmall, overflow: TextOverflow.ellipsis),
              Text(doc.type.label, style: t.bodySmall),
              Text('${effectiveMasks(doc).length} masked area(s)', style: t.bodySmall),
            ]),
          ),
          IconButton(
            tooltip: 'Delete ${doc.label}',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () => hunt.removeIdDoc(doc.id),
          ),
        ]),
        if (aadhaar)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Mask first 8 Aadhaar digits'),
            subtitle: const Text('Standard box over the number; last 4 stay readable'),
            value: doc.maskAadhaar,
            onChanged: (v) => hunt.updateIdDoc(doc.copyWith(maskAadhaar: v)),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: bytes == null ? null : () => showMaskEditor(context, doc, bytes),
            icon: const Icon(Icons.crop_free_rounded),
            label: const Text('Adjust mask'),
          ),
        ),
      ]),
    );
  }
}

typedef _NewIdMeta = ({IdDocumentType type, String label, bool maskAadhaar});

class _NewIdDialog extends StatefulWidget {
  const _NewIdDialog();

  @override
  State<_NewIdDialog> createState() => _NewIdDialogState();
}

class _NewIdDialogState extends State<_NewIdDialog> {
  IdDocumentType _type = IdDocumentType.aadhaar;
  bool _mask = true;
  final _label = TextEditingController();

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Add ID document'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              DropdownButtonFormField<IdDocumentType>(
                initialValue: _type,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Document type'),
                items: [for (final t in IdDocumentType.values) DropdownMenuItem(value: t, child: Text(t.label))],
                onChanged: (t) => setState(() => _type = t ?? _type),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _label,
                decoration: InputDecoration(labelText: 'Label', hintText: '${_type.label} (front)'),
              ),
              if (_type == IdDocumentType.aadhaar)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mask first 8 Aadhaar digits'),
                  value: _mask,
                  onChanged: (v) => setState(() => _mask = v),
                ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop<_NewIdMeta>(context, (
              type: _type,
              label: _label.text.trim().isEmpty ? _type.label : _label.text.trim(),
              maskAadhaar: _type == IdDocumentType.aadhaar && _mask,
            )),
            child: const Text('Add'),
          ),
        ],
      );
}

class _KycPackCard extends StatelessWidget {
  const _KycPackCard({required this.hunt});
  final HuntController hunt;

  Future<void> _generate(BuildContext context) async {
    final purpose = hunt.purpose;
    final today = DateTime.now();
    if (hunt.profile == null || purpose == null) {
      return showSnack(context, 'Save your renter profile and the sharing purpose first.');
    }
    if (purpose.validUntil.isBefore(DateTime(today.year, today.month, today.day))) {
      return showSnack(context, 'The sharing purpose has expired - pick a new "valid until" date.');
    }
    final share = AppScope.of(context).services.share;
    final bytes = await hunt.buildKycPdf();
    await share.sharePdf(bytes, 'RentShield_KYC_Pack.pdf');
  }

  @override
  Widget build(BuildContext context) {
    final p = hunt.purpose;
    Widget check(bool ok, String text) => Row(children: [
          Icon(ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
              size: 18, color: ok ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outline),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ]);
    return SectionCard(
      title: 'KYC Pack PDF',
      subtitle: 'Verified Renter Card + watermarked, masked IDs',
      icon: Icons.picture_as_pdf_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        check(hunt.profile != null, 'Renter profile'),
        check(p != null, p == null ? 'Sharing purpose' : 'For ${p.recipient} · until ${formatDate(p.validUntil)}'),
        check(hunt.idDocs.isNotEmpty, '${hunt.idDocs.length} ID document(s)'),
        const SizedBox(height: 12),
        FeatureGate(
          feature: Feature.kycPackPdf,
          child: Wrap(children: [
            AsyncActionButton(
              label: 'Generate KYC Pack PDF',
              icon: Icons.picture_as_pdf_rounded,
              onPressed: () => _generate(context),
            ),
          ]),
        ),
        const SizedBox(height: 8),
        Text(
          'Generated on this device. Share it only with the recipient named above; the watermark makes reuse '
          'for another flat or after the expiry date obvious.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ]),
    );
  }
}
