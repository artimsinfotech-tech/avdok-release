import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../../../database/database.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_textfield.dart';

/// Reference details typed on a bill (file number, loan account, sourcing
/// person and their phone) and printed in a card above the items table.
///
/// Stored per invoice in the `invoice` columns named by [key]. Which fields
/// are printed is set in Invoice Settings (`show_reference_details`,
/// `reference_detail_fields`); the bill form always shows all of them.
enum InvoiceReferenceField {
  fileNumber('file_number', 'File Number', 'File No.'),
  sourcingPersonName(
    'sourcing_person_name',
    'Sourcing Person Name',
    'Sourcing Person',
  ),
  sourcingPersonPhoneNumber(
    'sourcing_person_phone_number',
    'Sourcing Person Phone No.',
    'Sourcing Person Phone',
    isPhone: true,
  ),
  loanAccountNumber(
    'loan_account_number',
    'Loan Account Number',
    'Loan A/c No.',
  );

  const InvoiceReferenceField(
    this.key,
    this.label,
    this.printLabel, {
    this.isPhone = false,
  });

  /// Column name in `invoice` and key in `reference_detail_fields`.
  final String key;

  /// Label on the bill form and in Invoice Settings.
  final String label;

  /// Shorter label used in the printed card.
  final String printLabel;

  /// Phone fields take digits only; the rest are forced to capitals.
  final bool isPhone;

  String? valueOf(Invoice invoice) => switch (this) {
    fileNumber => invoice.fileNumber,
    sourcingPersonName => invoice.sourcingPersonName,
    sourcingPersonPhoneNumber => invoice.sourcingPersonPhoneNumber,
    loanAccountNumber => invoice.loanAccountNumber,
  };

  /// Cleans a typed value for saving: trimmed, capitals for text fields,
  /// null when empty.
  String? normalize(String raw) {
    final v = raw.trim();
    if (v.isEmpty) return null;
    return isPhone ? v : v.toUpperCase();
  }

  /// Sample values for the Invoice Settings preview.
  String get sampleValue => switch (this) {
    fileNumber => 'FN/2026/0142',
    sourcingPersonName => 'RAHUL SHARMA',
    sourcingPersonPhoneNumber => '9123456780',
    loanAccountNumber => 'HL0098234511',
  };

  /// Sample values of a second card for the Invoice Settings preview.
  String get secondSampleValue => switch (this) {
    fileNumber => 'FN/2026/0143',
    sourcingPersonName => 'AMIT VERMA',
    sourcingPersonPhoneNumber => '9876501234',
    loanAccountNumber => 'HL0098234599',
  };
}

/// Parses / encodes `invoice_settings.reference_detail_fields`.
/// null or empty means every field is printed.
class ReferenceFieldSelection {
  ReferenceFieldSelection._();

  static Set<InvoiceReferenceField> parse(String? raw) {
    final keys = (raw ?? '')
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    final picked = InvoiceReferenceField.values
        .where((f) => keys.contains(f.key))
        .toSet();
    return picked.isEmpty ? InvoiceReferenceField.values.toSet() : picked;
  }

  /// null when every field is selected, so fields added later show up by
  /// default.
  static String? encode(Set<InvoiceReferenceField> fields) {
    if (fields.isEmpty ||
        fields.length == InvoiceReferenceField.values.length) {
      return null;
    }
    return InvoiceReferenceField.values
        .where(fields.contains)
        .map((f) => f.key)
        .join(',');
  }

  static bool sameSelection(String? a, String? b) =>
      encode(parse(a)) == encode(parse(b));
}

/// The label/value pairs to print, in field order: only fields that are
/// selected in settings and have a value.
List<MapEntry<String, String>> referenceDetailEntries({
  required String? Function(InvoiceReferenceField field) valueOf,
  required Set<InvoiceReferenceField> selected,
}) {
  final entries = <MapEntry<String, String>>[];
  for (final field in InvoiceReferenceField.values) {
    if (!selected.contains(field)) continue;
    final value = valueOf(field)?.trim() ?? '';
    if (value.isEmpty) continue;
    entries.add(MapEntry(field.printLabel, value));
  }
  return entries;
}

/// The reference details laid out as a table with a serial number column:
/// one row per reference card, one column per field.
///
/// Shared by the PDF and the Invoice Settings preview so both print the same
/// columns and rows.
class ReferenceTable {
  /// Column titles after the serial number column.
  final List<String> headers;

  /// Relative width of each column in [headers] (the serial number column is
  /// fixed width).
  final List<double> flex;

  /// One list of cell texts per card (same length as [headers]; '' when the
  /// card has no value for that column).
  final List<List<String>> rows;

  const ReferenceTable(this.headers, this.flex, this.rows);

  /// Title of the serial number column.
  static const String serialHeader = 'Sl. No.';

  /// Width of the serial number column, in points.
  static const double serialWidth = 40;
}

/// Builds the [ReferenceTable] of [cards]: only fields that are selected and
/// have a value on at least one card become columns, and cards without any
/// printable value are left out. null when nothing is left to print.
ReferenceTable? referenceTableOf({
  required List<Map<InvoiceReferenceField, String?>> cards,
  required Set<InvoiceReferenceField> selected,
}) {
  String cell(
    Map<InvoiceReferenceField, String?> card,
    InvoiceReferenceField f,
  ) => card[f]?.trim() ?? '';

  final fields = [
    for (final f in InvoiceReferenceField.values)
      if (selected.contains(f) && cards.any((c) => cell(c, f).isNotEmpty)) f,
  ];
  if (fields.isEmpty) return null;
  final rows = [
    for (final c in cards)
      if (fields.any((f) => cell(c, f).isNotEmpty))
        [for (final f in fields) cell(c, f)],
  ];
  return ReferenceTable(
    [for (final f in fields) f.printLabel],
    [for (final f in fields) f.isPhone ? 0.9 : 1.2],
    rows,
  );
}

/// The details of the case an invoice is tagged to, as a one-row table
/// (Case No., Diary No., Applicant, Respondent: columns without a value are
/// left out; our client's side is marked "(Client)"). Printed below the
/// subject by the PDF and the Invoice Settings preview. Uses [ReferenceTable]
/// but is drawn without the serial number column. null when the case has
/// nothing to print.
ReferenceTable? caseDetailsTableOf({
  String? caseNumber,
  String? diaryNo,
  String? applicant,
  String? respondent,
  String? ourSide,
}) {
  String clean(String? v) => v?.trim() ?? '';
  final a = clean(applicant);
  final r = clean(respondent);
  final cols = <(String, double, String)>[
    ('Case No.', 1.3, clean(caseNumber)),
    ('Diary No.', 1.0, clean(diaryNo)),
    ('Applicant', 1.6, a.isEmpty || ourSide != 'Applicant' ? a : '$a (Client)'),
    (
      'Respondent',
      1.6,
      r.isEmpty || ourSide != 'Respondent' ? r : '$r (Client)',
    ),
  ].where((c) => c.$3.isNotEmpty).toList();
  if (cols.isEmpty) return null;
  return ReferenceTable(
    [for (final c in cols) c.$1],
    [for (final c in cols) c.$2],
    [
      [for (final c in cols) c.$3],
    ],
  );
}

/// [caseDetailsTableOf] for a stored [Case]; [clientName] resolves the client
/// side's name from its client record (the other side is typed on the case).
ReferenceTable? caseDetailsTableOfCase(
  Case c,
  String? Function(String? clientId) clientName,
) {
  var applicant = c.applicantName;
  var respondent = c.respondentName;
  if (c.courtProceeding == 'Applicant') {
    applicant = clientName(c.applicantClientId) ?? applicant;
  } else if (c.courtProceeding == 'Respondent') {
    respondent = clientName(c.respondentClientId) ?? respondent;
  }
  return caseDetailsTableOf(
    caseNumber: c.caseNumber,
    diaryNo: c.diaryNo,
    applicant: applicant,
    respondent: respondent,
    ourSide: c.courtProceeding,
  );
}

/// Sample case for the Invoice Settings preview.
ReferenceTable get kInvoiceCaseSampleTable => caseDetailsTableOf(
  caseNumber: 'CS/245/2026',
  diaryNo: '1187/2026',
  applicant: 'Rahul Sharma',
  respondent: 'ABC Finance Ltd.',
  ourSide: 'Applicant',
)!;

/// Key of the per-invoice subject (`invoice.subject`).
const String kInvoiceSubjectKey = 'subject';

/// Sample subject for the Invoice Settings preview.
const String kInvoiceSubjectSample =
    'Professional fees for loan documentation and legal verification of '
    'property papers';

/// A subject is printed only when it has text.
String? cleanInvoiceSubject(String? raw) {
  final v = raw?.trim() ?? '';
  return v.isEmpty ? null : v;
}

/// One reference card: a value per [InvoiceReferenceField].
class InvoiceReferenceCard {
  final Map<InvoiceReferenceField, TextEditingController> ctrls = {
    for (final f in InvoiceReferenceField.values) f: TextEditingController(),
  };

  InvoiceReferenceCard();

  /// A card filled from a decoded `reference_details` entry (keyed by
  /// [InvoiceReferenceField.key]).
  factory InvoiceReferenceCard.fromMap(Map<dynamic, dynamic> map) {
    final card = InvoiceReferenceCard();
    for (final f in InvoiceReferenceField.values) {
      card.ctrls[f]!.text = (map[f.key] as String?) ?? '';
    }
    return card;
  }

  TextEditingController operator [](InvoiceReferenceField field) =>
      ctrls[field]!;

  bool get isEmpty => ctrls.values.every((c) => c.text.trim().isEmpty);

  /// Cleaned values by column key (null for empty fields).
  Map<String, String?> toMap() => {
    for (final f in InvoiceReferenceField.values)
      f.key: f.normalize(ctrls[f]!.text),
  };

  void dispose() {
    for (final c in ctrls.values) {
      c.dispose();
    }
  }
}

/// Key of the extra reference cards (`invoice.reference_details`).
const String kInvoiceReferenceDetailsKey = 'reference_details';

/// Parses `invoice.reference_details`: the cards after the first one.
List<Map<String, String?>> parseExtraReferenceCards(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [
      for (final e in decoded)
        if (e is Map)
          {
            for (final f in InvoiceReferenceField.values)
              f.key: e[f.key] as String?,
          },
    ];
  } catch (_) {
    return const [];
  }
}

/// Every reference card of [invoice] in print order: the first card (the
/// `file_number` .. columns) and then the cards of `reference_details`. Cards
/// without any value are left out.
List<Map<InvoiceReferenceField, String?>> referenceCardsOf(Invoice invoice) {
  final cards = <Map<InvoiceReferenceField, String?>>[
    {for (final f in InvoiceReferenceField.values) f: f.valueOf(invoice)},
    for (final extra in parseExtraReferenceCards(invoice.referenceDetails))
      {for (final f in InvoiceReferenceField.values) f: extra[f.key]},
  ];
  return [
    for (final c in cards)
      if (c.values.any((v) => (v ?? '').trim().isNotEmpty)) c,
  ];
}

/// Text controllers for the reference cards (and the subject) of one bill.
///
/// The first card is stored in the `invoice` columns named by
/// [InvoiceReferenceField.key] (so reports and older app versions keep
/// working); every further card goes into `invoice.reference_details`.
class InvoiceReferenceControllers {
  /// Always at least one card.
  final List<InvoiceReferenceCard> cards = [InvoiceReferenceCard()];

  /// Free-text subject printed below the reference details.
  final TextEditingController subject = TextEditingController();

  /// The loaded invoice already had extra cards: keep sending the column so
  /// removing them clears it.
  bool _hadExtras = false;

  /// The first card (the single-card phone form edits this one).
  TextEditingController operator [](InvoiceReferenceField field) =>
      cards.first[field];

  void addCard() => cards.add(InvoiceReferenceCard());

  /// Removes [card]; the last remaining card is only cleared.
  void removeCard(InvoiceReferenceCard card) {
    if (cards.length == 1) {
      for (final c in card.ctrls.values) {
        c.clear();
      }
      return;
    }
    cards.remove(card);
    card.dispose();
  }

  void loadFrom(Invoice invoice) {
    for (final c in cards.skip(1)) {
      c.dispose();
    }
    cards.removeRange(1, cards.length);
    for (final f in InvoiceReferenceField.values) {
      cards.first[f].text = f.valueOf(invoice) ?? '';
    }
    final extras = parseExtraReferenceCards(invoice.referenceDetails);
    _hadExtras = invoice.referenceDetails != null;
    for (final e in extras) {
      cards.add(InvoiceReferenceCard.fromMap(e));
    }
    subject.text = invoice.subject ?? '';
  }

  bool get hasAny =>
      subject.text.trim().isNotEmpty || cards.any((c) => !c.isEmpty);

  /// Every reference column (null for empty ones, so clearing a field on
  /// update clears it in the database too). `reference_details` is only sent
  /// when there is something to store (or clear), so a bill without extra
  /// cards saves exactly as before.
  Map<String, String?> toPayload() {
    final extras = [
      for (final c in cards.skip(1))
        if (!c.isEmpty) c.toMap(),
    ];
    return {
      ...cards.first.toMap(),
      kInvoiceSubjectKey: cleanInvoiceSubject(subject.text),
      if (extras.isNotEmpty || _hadExtras)
        kInvoiceReferenceDetailsKey: extras.isEmpty ? null : jsonEncode(extras),
    };
  }

  /// The stored values of [invoice], keyed like [toPayload] (approval
  /// old_data).
  static Map<String, String?> payloadOf(Invoice invoice) => {
    for (final f in InvoiceReferenceField.values) f.key: f.valueOf(invoice),
    kInvoiceSubjectKey: invoice.subject,
    if (invoice.referenceDetails != null)
      kInvoiceReferenceDetailsKey: invoice.referenceDetails,
    if (invoice.caseId != null) 'case_id': invoice.caseId,
  };

  void dispose() {
    for (final c in cards) {
      c.dispose();
    }
    subject.dispose();
  }
}

/// The reference fields on the bill form. Lays them out in one line when
/// there is room (web), otherwise in rows of three or one under the other.
class InvoiceReferenceDetailsForm extends StatelessWidget {
  final InvoiceReferenceControllers controllers;
  final ValueChanged<String>? onChanged;
  final Color? fillColor;

  const InvoiceReferenceDetailsForm({
    super.key,
    required this.controllers,
    this.onChanged,
    this.fillColor,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final perRow = width >= 1000
            ? InvoiceReferenceField.values.length
            : width >= 600
            ? 3
            : 1;
        const gap = 16.0;
        final fields = InvoiceReferenceField.values;
        final rows = <Widget>[];
        for (var start = 0; start < fields.length; start += perRow) {
          final chunk = fields.skip(start).take(perRow).toList();
          rows.add(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < perRow; i++) ...[
                  if (i > 0) const SizedBox(width: gap),
                  Expanded(
                    child: i < chunk.length
                        ? _field(chunk[i])
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var r = 0; r < rows.length; r++) ...[
              if (r > 0) const SizedBox(height: 12),
              rows[r],
            ],
          ],
        );
      },
    );
  }

  Widget _field(InvoiceReferenceField field) {
    return CustomTextField(
      controller: controllers[field],
      title: field.label,
      hintText: field.isPhone
          ? 'Phone number'
          : 'Enter ${field.label.toLowerCase()}',
      isPhone: field.isPhone,
      isUpperCase: !field.isPhone,
      capitalization: field.isPhone
          ? TextCapitalization.none
          : TextCapitalization.characters,
      fillColor: fillColor,
      onChanged: onChanged,
    );
  }
}

/// The subject box on the bill form: free text, at least two lines tall.
class InvoiceSubjectField extends StatelessWidget {
  final InvoiceReferenceControllers controllers;
  final ValueChanged<String>? onChanged;
  final Color? fillColor;

  /// Marks the field required (Cash Ledger bills must carry a subject).
  final bool isRequired;

  const InvoiceSubjectField({
    super.key,
    required this.controllers,
    this.onChanged,
    this.fillColor,
    this.isRequired = false,
  });

  @override
  Widget build(BuildContext context) {
    return CustomTextField(
      controller: controllers.subject,
      title: 'Subject (optional)',
      isRequired: isRequired,
      hintText: 'Enter subject (printed below the reference details)',
      capitalization: TextCapitalization.sentences,
      minLines: 2,
      maxLines: 6,
      fillColor: fillColor,
      onChanged: onChanged,
    );
  }
}

/// The reference cards on the bill form (web): one card per file / loan, each
/// with file number, sourcing person, sourcing person phone and loan account
/// number, and an "Add New" button below for more.
class InvoiceReferenceCardsEditor extends StatefulWidget {
  final InvoiceReferenceControllers controllers;
  final Color? fillColor;

  /// Called after a card is added or removed.
  final VoidCallback? onChanged;

  const InvoiceReferenceCardsEditor({
    super.key,
    required this.controllers,
    this.fillColor,
    this.onChanged,
  });

  @override
  State<InvoiceReferenceCardsEditor> createState() =>
      _InvoiceReferenceCardsEditorState();
}

class _InvoiceReferenceCardsEditorState
    extends State<InvoiceReferenceCardsEditor> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final cards = widget.controllers.cards;
    // "Add New" is always shown; pressing it while the last card is still
    // empty shows a toast asking the user to fill it first.
    return ListenableBuilder(
      listenable: Listenable.merge([for (final c in cards) ...c.ctrls.values]),
      builder: (context, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'REFERENCE DETAILS (OPTIONAL)',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface.withValues(alpha: 0.5),
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < cards.length; i++) ...[
              _card(context, cards[i], i),
              const SizedBox(height: 12),
            ],
            TextButton.icon(
              onPressed: () {
                if (cards.last.isEmpty) {
                  ToastService.show(
                    'Please fill at least one reference detail first',
                    type: ToastType.error,
                  );
                  return;
                }
                setState(widget.controllers.addCard);
                widget.onChanged?.call();
              },
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add New'),
              style: TextButton.styleFrom(
                foregroundColor: colorScheme.primary,
                backgroundColor: colorScheme.primary.withValues(alpha: 0.08),
                side: BorderSide(
                  color: colorScheme.primary.withValues(alpha: 0.3),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _card(BuildContext context, InvoiceReferenceCard card, int index) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final fields = InvoiceReferenceField.values;
    return Container(
      key: ObjectKey(card),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      decoration: BoxDecoration(
        color: colorScheme.primary.withValues(alpha: 0.02),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Reference ${index + 1}',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
              const Spacer(),
              // The last card cannot be deleted, only cleared by editing.
              if (widget.controllers.cards.length > 1)
                Tooltip(
                  message: 'Remove this card',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      setState(() => widget.controllers.removeCard(card));
                      widget.onChanged?.call();
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.delete_forever,
                        size: 18,
                        color: colorScheme.error,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          // One field under the other: file number, sourcing person name,
          // sourcing person phone number, loan account number.
          for (var i = 0; i < fields.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            _field(card, fields[i]),
          ],
        ],
      ),
    );
  }

  Widget _field(InvoiceReferenceCard card, InvoiceReferenceField field) {
    return CustomTextField(
      controller: card[field],
      title: field.label,
      hintText: field.isPhone
          ? 'Phone number'
          : 'Enter ${field.label.toLowerCase()}',
      isPhone: field.isPhone,
      isUpperCase: !field.isPhone,
      capitalization: field.isPhone
          ? TextCapitalization.none
          : TextCapitalization.characters,
      fillColor: widget.fillColor,
    );
  }
}
