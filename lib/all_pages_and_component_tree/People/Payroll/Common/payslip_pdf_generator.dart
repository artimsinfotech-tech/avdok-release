import '../../../../services/image_cache/storage_image_cache.dart';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../database/database.dart';
import '../../../../Global/widgets/file_viewer.dart'
    show resolveStorageUrl;
import '../../../../services/globals.dart';
import 'add_or_edit_salary_and_payout.dart';

/// One amount line rendered in the payslip PDF breakup tables: a salary
/// structure component, a recurring "Other Addition" / "Other Deduction"
/// entry, or a deduction such as PF, loan recovery, absence or paid leave.
///
/// The panel's richer `_PayslipItem` record also carries a `kind` tag; named
/// record fields are not width-subtyping compatible, so callers project it
/// down to this shape.
typedef PayslipPdfItem = ({String name, double amount});

/// Fetches and decodes the firm logo image for rendering in the PDF.
/// Fails silently without blocking payslip generation if the image cannot be loaded.
Future<pw.MemoryImage?> _fetchFirmLogo(String? logoPath) async {
  if (logoPath == null || logoPath.trim().isEmpty) return null;
  try {
    // Through the image cache: decrypted, and available offline.
    final bytes = await StorageImageCache.load(
      resolveStorageUrl(logoPath),
    ).timeout(const Duration(seconds: 4));
    if (bytes != null && bytes.isNotEmpty) return pw.MemoryImage(bytes);
  } catch (e) {
    // If the logo download times out or fails (e.g. offline), proceed without logo.
  }
  return null;
}

/// Builds the redesigned payslip PDF for [month] and returns its raw bytes.
///
/// [additions] and [deductions] are the already-resolved line items — for a
/// generated payslip they come from the persisted `payslip_list` row, and
/// for the still-running month from the employee's live salary structure,
/// PF, loans, absences and recurring items. [generatedOn] and [paidOn] are
/// printed in the footer when present; [pfConfig] supplies the UAN / PF
/// member id and [payrollConfig] the EPFO establishment id.
Future<Uint8List> buildPayslipPdfBytes({
  required DateTime month,
  required AppUser employee,
  required PayoutDetails payoutDetails,
  required List<PayslipPdfItem> additions,
  required List<PayslipPdfItem> deductions,
  DateTime? generatedOn,
  DateTime? paidOn,
  PerEmployeePfConfig? pfConfig,
  PayrollConfiguration? payrollConfig,
}) async {
  final currency = NumberFormat('#,##0.00');

  // Noto Sans font covers ₹ glyph, Latin and modern unicode names.
  final notoSans = await PdfGoogleFonts.notoSansRegular();
  final notoSansMedium = await PdfGoogleFonts.notoSansMedium();
  final notoSansBold = await PdfGoogleFonts.notoSansBold();

  final monthLabel = DateFormat('MMMM yyyy').format(month);
  final firm = Globals.firmDetails;
  final isBankPayout = payoutDetails.isBank;
  final firmName = (firm?.firmName ?? '').trim();
  final firmPlace = [
    firm?.landmark,
    firm?.city,
    firm?.state,
    if (firm?.pincode != null && firm!.pincode!.trim().isNotEmpty)
      'PIN - ${firm.pincode!.trim()}',
  ].whereType<String>().where((p) => p.trim().isNotEmpty).join(', ');

  final gross = _sumAmounts(additions);
  final totalDeductions = _sumAmounts(deductions);
  final netPay = gross - totalDeductions;

  String amount(double value) => 'Rs. ${currency.format(value)}';

  // Fetch firm logo if configured
  final pw.MemoryImage? logoImage = await _fetchFirmLogo(firm?.firmLogo);

  // Styling palette
  final primaryDark = PdfColor.fromInt(0xFF0F172A);
  final slate600 = PdfColor.fromInt(0xFF475569);
  final slate500 = PdfColor.fromInt(0xFF64748B);
  final slate400 = PdfColor.fromInt(0xFF94A3B8);
  final borderColor = PdfColor.fromInt(0xFFE2E8F0);
  final cardBg = PdfColor.fromInt(0xFFF8FAFC);
  final tableHeaderBg = PdfColor.fromInt(0xFFF1F5F9);
  final greenBg = PdfColor.fromInt(0xFFECFDF5);
  final greenBorder = PdfColor.fromInt(0xFFA7F3D0);
  final greenText = PdfColor.fromInt(0xFF065F46);

  pw.Widget buildInfoRow(String label, String? value, {bool isMono = false}) {
    final text = (value == null || value.trim().isEmpty) ? '—' : value.trim();
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 82,
            child: pw.Text(
              label,
              style: pw.TextStyle(
                fontSize: 8.5,
                color: slate500,
                font: notoSansMedium,
              ),
            ),
          ),
          pw.Text(': ', style: pw.TextStyle(fontSize: 8.5, color: slate400)),
          pw.Expanded(
            child: pw.Text(
              text,
              style: pw.TextStyle(
                fontSize: 8.5,
                color: primaryDark,
                font: notoSansMedium,
                letterSpacing: isMono ? 0.8 : 0.0,
              ),
            ),
          ),
        ],
      ),
    );
  }

  pw.Widget buildAmountsTable({
    required String title,
    required List<PayslipPdfItem> items,
    required double total,
    required String totalLabel,
    required bool isEarnings,
  }) {
    return pw.Container(
      decoration: pw.BoxDecoration(
        color: PdfColors.white,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
        border: pw.Border.all(color: borderColor, width: 0.8),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          // Header
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: pw.BoxDecoration(
              color: tableHeaderBg,
              borderRadius: const pw.BorderRadius.vertical(
                top: pw.Radius.circular(5),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  title.toUpperCase(),
                  style: pw.TextStyle(
                    fontSize: 9,
                    font: notoSansBold,
                    color: primaryDark,
                    letterSpacing: 0.6,
                  ),
                ),
                pw.Text(
                  'AMOUNT',
                  style: pw.TextStyle(
                    fontSize: 9,
                    font: notoSansBold,
                    color: primaryDark,
                    letterSpacing: 0.6,
                  ),
                ),
              ],
            ),
          ),
          pw.Divider(height: 0.8, thickness: 0.8, color: borderColor),

          // Items
          if (items.isEmpty)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 14),
              child: pw.Center(
                child: pw.Text(
                  isEarnings
                      ? 'No earnings recorded'
                      : 'No deductions recorded',
                  style: pw.TextStyle(
                    fontSize: 8.5,
                    color: slate400,
                    font: notoSans,
                  ),
                ),
              ),
            )
          else
            pw.Column(
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5.5,
                    ),
                    color: i % 2 == 1
                        ? PdfColor.fromInt(0xFFFAFAFA)
                        : PdfColors.white,
                    child: pw.Row(
                      children: [
                        pw.Expanded(
                          child: pw.Text(
                            items[i].name,
                            style: pw.TextStyle(
                              fontSize: 8.5,
                              color: primaryDark,
                              font: notoSans,
                            ),
                          ),
                        ),
                        pw.Text(
                          amount(items[i].amount),
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            color: primaryDark,
                            font: notoSansMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (i < items.length - 1)
                    pw.Divider(
                      height: 0.5,
                      thickness: 0.5,
                      color: PdfColor.fromInt(0xFFF1F5F9),
                    ),
                ],
              ],
            ),

          // Footer Total
          pw.Divider(height: 0.8, thickness: 0.8, color: borderColor),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: pw.BoxDecoration(
              color: tableHeaderBg,
              borderRadius: const pw.BorderRadius.vertical(
                bottom: pw.Radius.circular(5),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  totalLabel,
                  style: pw.TextStyle(
                    fontSize: 9,
                    font: notoSansBold,
                    color: primaryDark,
                  ),
                ),
                pw.Text(
                  amount(total),
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    font: notoSansBold,
                    color: isEarnings
                        ? PdfColor.fromInt(0xFF0F766E)
                        : primaryDark,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 32),
      theme: pw.ThemeData.withFont(base: notoSans, bold: notoSansBold),
      build: (context) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            // ── 1. Header with Logo & Firm Details ──
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                // Firm Logo & Identity
                pw.Expanded(
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      if (logoImage != null) ...[
                        pw.Container(
                          width: 48,
                          height: 48,
                          margin: const pw.EdgeInsets.only(right: 12),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.white,
                            borderRadius: const pw.BorderRadius.all(
                              pw.Radius.circular(8),
                            ),
                            border: pw.Border.all(
                              color: borderColor,
                              width: 0.8,
                            ),
                          ),
                          // Only the border width: the logo fills the frame.
                          padding: const pw.EdgeInsets.all(0.8),
                          child: pw.ClipRRect(
                            horizontalRadius: 7,
                            verticalRadius: 7,
                            child: pw.Image(
                              logoImage,
                              width: 46.4,
                              height: 46.4,
                              fit: pw.BoxFit.cover,
                            ),
                          ),
                        ),
                      ],
                      pw.Expanded(
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              firmName.isNotEmpty ? firmName : 'Payslip',
                              style: pw.TextStyle(
                                fontSize: 16,
                                font: notoSansBold,
                                color: primaryDark,
                              ),
                            ),
                            if (firmPlace.isNotEmpty) ...[
                              pw.SizedBox(height: 2),
                              pw.Text(
                                firmPlace,
                                style: pw.TextStyle(
                                  fontSize: 8.5,
                                  color: slate600,
                                  font: notoSans,
                                ),
                              ),
                            ],
                            if ((firm?.gstNumber ?? '').trim().isNotEmpty) ...[
                              pw.SizedBox(height: 1.5),
                              pw.Text(
                                'GSTIN: ${firm!.gstNumber!.trim()}',
                                style: pw.TextStyle(
                                  fontSize: 8,
                                  color: slate500,
                                  font: notoSansMedium,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                pw.SizedBox(width: 16),

                // Payslip Title & Month Badge
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'PAYSLIP',
                      style: pw.TextStyle(
                        fontSize: 18,
                        font: notoSansBold,
                        letterSpacing: 2.5,
                        color: primaryDark,
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: pw.BoxDecoration(
                        color: tableHeaderBg,
                        borderRadius: const pw.BorderRadius.all(
                          pw.Radius.circular(4),
                        ),
                        border: pw.Border.all(color: borderColor, width: 0.6),
                      ),
                      child: pw.Text(
                        monthLabel,
                        style: pw.TextStyle(
                          fontSize: 9.5,
                          font: notoSansBold,
                          color: primaryDark,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),

            pw.SizedBox(height: 12),
            pw.Divider(color: borderColor, thickness: 1),
            pw.SizedBox(height: 10),

            // ── 2. Employee and Payment Details Card ──
            pw.Container(
              padding: const pw.EdgeInsets.all(12),
              decoration: pw.BoxDecoration(
                color: cardBg,
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8)),
                border: pw.Border.all(color: borderColor, width: 0.8),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  // Left: Employee Information
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'EMPLOYEE INFORMATION',
                          style: pw.TextStyle(
                            fontSize: 8,
                            font: notoSansBold,
                            color: slate500,
                            letterSpacing: 0.5,
                          ),
                        ),
                        pw.SizedBox(height: 5),
                        buildInfoRow('Name', employee.name),
                        buildInfoRow('Employee ID', employee.employeeId),
                        buildInfoRow('Email', employee.email),
                        if ((pfConfig?.uanNumber ?? '').trim().isNotEmpty)
                          buildInfoRow(
                            'UAN',
                            pfConfig?.uanNumber,
                            isMono: true,
                          ),
                        if ((pfConfig?.pfMemberId ?? '').trim().isNotEmpty)
                          buildInfoRow(
                            'PF Member ID',
                            pfConfig?.pfMemberId,
                            isMono: true,
                          ),
                      ],
                    ),
                  ),

                  pw.Container(
                    width: 0.8,
                    height: 80,
                    margin: const pw.EdgeInsets.symmetric(horizontal: 16),
                    color: borderColor,
                  ),

                  // Right: Disbursement & Bank Details
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'PAYOUT & BANK DETAILS',
                          style: pw.TextStyle(
                            fontSize: 8,
                            font: notoSansBold,
                            color: slate500,
                            letterSpacing: 0.5,
                          ),
                        ),
                        pw.SizedBox(height: 5),
                        buildInfoRow(
                          'Payout Mode',
                          isBankPayout ? 'Bank Transfer' : 'Direct Cash',
                        ),
                        if (isBankPayout) ...[
                          buildInfoRow('Bank Name', payoutDetails.bankName),
                          buildInfoRow(
                            'Account No',
                            payoutDetails.accountNumber == null
                                ? null
                                : _maskAccountNumber(
                                    payoutDetails.accountNumber!,
                                  ),
                            isMono: true,
                          ),
                          if ((payoutDetails.ifscCode ?? '').trim().isNotEmpty)
                            buildInfoRow(
                              'IFSC Code',
                              payoutDetails.ifscCode,
                              isMono: true,
                            ),
                        ],
                        if (paidOn != null)
                          buildInfoRow(
                            'Payment Date',
                            DateFormat('dd MMM yyyy').format(paidOn),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            pw.SizedBox(height: 14),

            // ── 3. Earnings & Deductions Tables ──
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: buildAmountsTable(
                    title: 'Earnings',
                    items: additions,
                    total: gross,
                    totalLabel: 'Total Earnings',
                    isEarnings: true,
                  ),
                ),
                pw.SizedBox(width: 14),
                pw.Expanded(
                  child: buildAmountsTable(
                    title: 'Deductions',
                    items: deductions,
                    total: totalDeductions,
                    totalLabel: 'Total Deductions',
                    isEarnings: false,
                  ),
                ),
              ],
            ),

            pw.SizedBox(height: 14),

            // ── 4. Gross Salary Banner (Updated text per user request) ──
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
              decoration: pw.BoxDecoration(
                color: greenBg,
                border: pw.Border.all(color: greenBorder, width: 1),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'Gross Salary',
                            style: pw.TextStyle(
                              fontSize: 11.5,
                              font: notoSansBold,
                              color: greenText,
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            'Total Earnings (${amount(gross)}) - Total Deductions (${amount(totalDeductions)})',
                            style: pw.TextStyle(
                              fontSize: 8,
                              color: PdfColor.fromInt(0xFF047857),
                              font: notoSans,
                            ),
                          ),
                        ],
                      ),
                      pw.Text(
                        amount(netPay),
                        style: pw.TextStyle(
                          fontSize: 14,
                          font: notoSansBold,
                          color: greenText,
                        ),
                      ),
                    ],
                  ),
                  pw.SizedBox(height: 6),
                  pw.Divider(
                    height: 0.5,
                    thickness: 0.5,
                    color: PdfColor.fromInt(0xFF86EFAC),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'Amount in Words: ',
                        style: pw.TextStyle(
                          fontSize: 8,
                          font: notoSansBold,
                          color: greenText,
                        ),
                      ),
                      pw.Expanded(
                        child: pw.Text(
                          _formatAmountInWords(netPay),
                          style: pw.TextStyle(
                            fontSize: 8,
                            font: notoSansMedium,
                            color: greenText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            pw.Spacer(),

            // ── 5. Metadata Bar & Footer ──
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 6,
              ),
              decoration: pw.BoxDecoration(
                color: cardBg,
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
                border: pw.Border.all(color: borderColor, width: 0.6),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  if (generatedOn != null)
                    pw.Text(
                      'Generated: ${DateFormat('dd MMM yyyy, hh:mm a').format(generatedOn)}',
                      style: pw.TextStyle(fontSize: 8, color: slate500),
                    ),
                  if (paidOn != null)
                    pw.Text(
                      'Salary Paid: ${DateFormat('dd MMM yyyy').format(paidOn)}',
                      style: pw.TextStyle(fontSize: 8, color: slate500),
                    ),
                  if ((payrollConfig?.epfoEstablishmentId ?? '')
                      .trim()
                      .isNotEmpty)
                    pw.Text(
                      'EPFO Est. ID: ${payrollConfig!.epfoEstablishmentId!.trim()}',
                      style: pw.TextStyle(fontSize: 8, color: slate500),
                    ),
                ],
              ),
            ),

            pw.SizedBox(height: 8),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'This is a computer-generated document and does not require an authorized signature.',
                  style: pw.TextStyle(fontSize: 7.5, color: slate400),
                ),
                pw.Text(
                  'Confidential',
                  style: pw.TextStyle(
                    fontSize: 7.5,
                    color: slate400,
                    font: notoSansMedium,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    ),
  );
  return doc.save();
}

/// Sums the line items of one payslip breakup table.
double _sumAmounts(List<PayslipPdfItem> items) =>
    items.fold(0.0, (sum, item) => sum + item.amount);

/// Masks all but the last four digits of [acc] for display on the payslip.
String _maskAccountNumber(String acc) {
  final trimmed = acc.trim();
  if (trimmed.length <= 4) return trimmed;
  final last4 = trimmed.substring(trimmed.length - 4);
  return '•••• •••• $last4';
}

const List<String> _wordOnes = [
  '',
  'one',
  'two',
  'three',
  'four',
  'five',
  'six',
  'seven',
  'eight',
  'nine',
  'ten',
  'eleven',
  'twelve',
  'thirteen',
  'fourteen',
  'fifteen',
  'sixteen',
  'seventeen',
  'eighteen',
  'nineteen',
];

const List<String> _wordTens = [
  '',
  '',
  'twenty',
  'thirty',
  'forty',
  'fifty',
  'sixty',
  'seventy',
  'eighty',
  'ninety',
];

String _twoDigitWords(int n) {
  if (n <= 0) return '';
  if (n < 20) return _wordOnes[n];
  final tens = _wordTens[n ~/ 10];
  final ones = n % 10;
  return ones == 0 ? tens : '$tens ${_wordOnes[ones]}';
}

String _threeDigitWords(int n) {
  if (n <= 0) return '';
  if (n < 100) return _twoDigitWords(n);
  final hundreds = '${_wordOnes[n ~/ 100]} hundred';
  final rest = _twoDigitWords(n % 100);
  return rest.isEmpty ? hundreds : '$hundreds $rest';
}

String _amountInWords(int amount) {
  if (amount <= 0) return 'zero';

  final parts = <String>[];
  final crore = amount ~/ 10000000;
  final lakh = (amount ~/ 100000) % 100;
  final thousand = (amount ~/ 1000) % 100;
  final rest = amount % 1000;

  if (crore > 0) parts.add('${_amountInWords(crore)} crore');
  if (lakh > 0) parts.add('${_twoDigitWords(lakh)} lakh');
  if (thousand > 0) parts.add('${_twoDigitWords(thousand)} thousand');
  if (rest > 0) parts.add(_threeDigitWords(rest));
  return parts.join(' ');
}

String _titleCaseWords(String words) {
  return words
      .split(' ')
      .where((w) => w.isNotEmpty)
      .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');
}

/// Formats [amount] into Indian currency words representation:
/// e.g. 45000 -> "Rupees Forty Five Thousand Only"
/// or 45000.50 -> "Rupees Forty Five Thousand and Fifty Paise Only"
String _formatAmountInWords(double amount) {
  if (amount <= 0) return 'Rupees Zero Only';
  final int rupees = amount.floor();
  final int paise = ((amount - rupees) * 100).round();

  final rupeesWords = _titleCaseWords(_amountInWords(rupees));
  if (paise > 0) {
    final paiseWords = _titleCaseWords(_amountInWords(paise));
    return 'Rupees $rupeesWords and $paiseWords Paise Only';
  }
  return 'Rupees $rupeesWords Only';
}
