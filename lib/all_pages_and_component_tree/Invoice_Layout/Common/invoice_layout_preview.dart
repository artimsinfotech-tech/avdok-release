import 'dart:math' as math;
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../../../../services/globals.dart';
import 'image_size.dart';
import '../../Accounts/Invoice/Common/invoice_reference_details.dart';
import '../../../../Global/widgets/file_viewer.dart' show storageImageProvider;

/// A stateless live-preview widget that renders the invoice paper sheet.
/// Zoom is controlled externally via [scale].
class InvoiceLayoutPreview extends StatefulWidget {
  final String selectedTemplate;
  final Color selectedAccentColor;
  final String selectedFontFamily;
  final double scale;

  // Firm info
  final bool showLogo;
  final bool useCustomLogo;
  final Uint8List? customLogoBytes;
  final bool useCustomFirmName;
  final String customFirmName;
  final bool useCustomAddress;
  final String customAddress;
  final bool useCustomEmail;
  final String customEmail;
  final bool useCustomPhone;
  final String customPhone;

  // Content toggles
  final bool showTerms;
  final String termsText;
  final bool showBankDetails;
  final String bankName;
  final String accountName;
  final String accountNumber;
  final String ifscCode;
  final String upiId;

  // Payment QR / UPI
  final bool showPaymentUpi;
  final bool showPaymentQr;
  final Uint8List? paymentQrBytes;
  final String? paymentQrUrl;

  // Signature
  final bool enableSignature;
  final bool showImageSignature;
  final Uint8List? signatureBytes;
  final String signatoryTitle;
  final String? customLogoUrl;
  final String? signatureUrl;
  // Image sizes, percent of default (100).
  final int logoSizePercent;
  final int signatureSizePercent;
  final int paymentQrSizePercent;
  final bool showAdvokAdd;
  // Table columns
  final bool showQtyColumn;
  final bool showDiscountColumn;

  /// Sample invoice number in the configured format.
  final String invoiceNumber;
  // GST / PAN
  final bool useCustomGst;
  final String customGst;
  final bool showPanNumber;
  final bool useCustomPan;
  final String customPan;
  // Reference details card (sample values)
  final bool showReferenceDetails;
  final Set<InvoiceReferenceField> referenceFields;

  const InvoiceLayoutPreview({
    super.key,
    required this.selectedTemplate,
    required this.selectedAccentColor,
    required this.selectedFontFamily,
    this.scale = 1.0,
    required this.showLogo,
    required this.useCustomLogo,
    required this.customLogoBytes,
    required this.useCustomFirmName,
    required this.customFirmName,
    required this.useCustomAddress,
    required this.customAddress,
    required this.useCustomEmail,
    required this.customEmail,
    required this.useCustomPhone,
    required this.customPhone,
    required this.showTerms,
    required this.termsText,
    required this.showBankDetails,
    required this.bankName,
    required this.accountName,
    required this.accountNumber,
    required this.ifscCode,
    required this.upiId,
    this.showPaymentUpi = false,
    this.showPaymentQr = false,
    this.paymentQrBytes,
    this.paymentQrUrl,
    required this.enableSignature,
    required this.showImageSignature,
    required this.signatureBytes,
    required this.signatoryTitle,
    required this.showAdvokAdd,
    this.showQtyColumn = true,
    this.showDiscountColumn = true,
    this.invoiceNumber = 'INV-25-26-0089',
    required this.useCustomGst,
    required this.customGst,
    required this.showPanNumber,
    required this.useCustomPan,
    required this.customPan,
    this.customLogoUrl,
    this.signatureUrl,
    this.logoSizePercent = kImageSizeDefault,
    this.signatureSizePercent = kImageSizeDefault,
    this.paymentQrSizePercent = kImageSizeDefault,
    this.showReferenceDetails = true,
    this.referenceFields = const {
      InvoiceReferenceField.fileNumber,
      InvoiceReferenceField.sourcingPersonName,
      InvoiceReferenceField.sourcingPersonPhoneNumber,
      InvoiceReferenceField.loanAccountNumber,
    },
  });

  /// The sheet is one A4 page in PDF points (PdfPageFormat.a4), the same page
  /// generateInvoicePdf prints on.
  static const double pageWidth = 21.0 * 72.0 / 2.54;
  static const double pageHeight = 29.7 * 72.0 / 2.54;

  @override
  State<InvoiceLayoutPreview> createState() => _InvoiceLayoutPreviewState();
}

class _InvoiceLayoutPreviewState extends State<InvoiceLayoutPreview> {
  // ── Resolved firm data ────────────────────────────────────────────────────

  String get _firmName => widget.useCustomFirmName
      ? widget.customFirmName
      : (Globals.firmDetails?.firmName ?? 'Avdok Law Offices');

  String get _firmEmail => widget.useCustomEmail
      ? widget.customEmail
      : (Globals.userDetails?.email ?? 'contact@advoklaw.com');

  String get _firmPhone => widget.useCustomPhone
      ? widget.customPhone
      : (Globals.userDetails?.phoneNumber ?? '+91 98765 43210');

  String get _firmAddress {
    if (widget.useCustomAddress) return widget.customAddress;
    final firm = Globals.firmDetails;
    if (firm == null) return '404 Court Complex, New Delhi, Delhi 110001';
    final parts = [
      if (firm.landmark != null && firm.landmark!.trim().isNotEmpty)
        firm.landmark!.trim(),
      if (firm.city != null && firm.city!.trim().isNotEmpty) firm.city!.trim(),
      if (firm.state != null && firm.state!.trim().isNotEmpty)
        firm.state!.trim(),
      if (firm.pincode != null && firm.pincode!.trim().isNotEmpty)
        firm.pincode!.trim(),
    ];
    return parts.isEmpty
        ? '404 Court Complex, New Delhi, Delhi 110001'
        : parts.join(', ');
  }

  String? get _gstNumber {
    final v = widget.useCustomGst
        ? widget.customGst
        : (Globals.firmDetails?.gstNumber ?? '');
    return v.trim().isEmpty ? null : v.trim();
  }

  String? get _panNumber {
    if (!widget.showPanNumber) return null;
    final v = widget.useCustomPan
        ? widget.customPan
        : (Globals.firmDetails?.pancardNumber ?? '');
    return v.trim().isEmpty ? null : v.trim();
  }

  // ── Text style helper ─────────────────────────────────────────────────────
  //
  // generateInvoicePdf prints every family with one of the built-in PDF fonts
  // (Helvetica, Times or Courier) in only two weights, regular and bold. The
  // preview uses their metric-compatible Google Fonts (Arimo, Tinos, Cousine)
  // and the PDF's own line heights, so text wraps and stacks the same way.

  bool get _isSerifFamily => const {
    'Playfair Display',
    'Lora',
    'Merriweather',
  }.contains(widget.selectedFontFamily);

  bool get _isMonoFamily => widget.selectedFontFamily == 'Roboto Mono';

  /// One line of PDF text, as a multiple of the font size: ascent - descent
  /// of the built-in font (pdf 3.12 PdfFont metrics). _ts sets it as the
  /// style's height; _PdfText makes lines with fallback characters taller.
  double _pdfLineHeight(bool bold) {
    if (_isMonoFamily) return 1.13;
    if (_isSerifFamily) return bold ? 1.153 : 1.116;
    return bold ? 1.19 : 1.156;
  }

  static final _boldWeights = {
    FontWeight.w600,
    FontWeight.w700,
    FontWeight.w800,
    FontWeight.w900,
  };

  TextStyle _ts({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
  }) {
    final c = color ?? Colors.black;
    final bold = _boldWeights.contains(fontWeight);
    final height = fontSize == null ? null : _pdfLineHeight(bold);
    final weight = bold ? FontWeight.bold : FontWeight.normal;
    if (_isMonoFamily) {
      return GoogleFonts.cousine(
        fontSize: fontSize,
        fontWeight: weight,
        color: c,
        height: height,
        letterSpacing: letterSpacing,
      );
    }
    if (_isSerifFamily) {
      return GoogleFonts.tinos(
        fontSize: fontSize,
        fontWeight: weight,
        color: c,
        height: height,
        letterSpacing: letterSpacing,
      );
    }
    return GoogleFonts.arimo(
      fontSize: fontSize,
      fontWeight: weight,
      color: c,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  // ── Logo widget ───────────────────────────────────────────────────────────

  Widget _logoWidget(Color accentColor, bool inverse) {
    final size = scaledImageSize(42, widget.logoSizePercent);
    // Same as the PDF: the logo fills (crops to) the whole frame, on a
    // white backing so a transparent logo stays visible on the accent header.
    Widget framed(Widget image) => ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: Colors.white,
        child: SizedBox(width: size, height: size, child: image),
      ),
    );

    if (widget.useCustomLogo) {
      if (widget.customLogoBytes != null) {
        return framed(
          Image.memory(
            widget.customLogoBytes!,
            width: size,
            height: size,
            fit: BoxFit.cover,
          ),
        );
      } else if (widget.customLogoUrl != null &&
          widget.customLogoUrl!.isNotEmpty) {
        return framed(
          Image(
            image: storageImageProvider(widget.customLogoUrl!),
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _mockLogo(accentColor, inverse),
          ),
        );
      }
    }
    final firmLogoUrl = Globals.firmDetails?.firmLogo;
    if (!widget.useCustomLogo &&
        firmLogoUrl != null &&
        firmLogoUrl.isNotEmpty) {
      return framed(
        Image(
          image: storageImageProvider(firmLogoUrl),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _mockLogo(accentColor, inverse),
        ),
      );
    }
    return _mockLogo(accentColor, inverse);
  }

  Widget _mockLogo(Color color, bool inverse) {
    final size = scaledImageSize(42, widget.logoSizePercent);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: inverse ? Colors.white : color,
        borderRadius: BorderRadius.circular(8),
      ),
      alignment: Alignment.center,
      // Same as the PDF's mock logo: the firm's initial in the bold font.
      child: _PdfText(
        _firmName.isNotEmpty ? _firmName.substring(0, 1).toUpperCase() : 'A',
        style: _ts(
          fontSize: size * 22 / 42,
          fontWeight: FontWeight.bold,
          color: inverse ? color : Colors.white,
        ),
      ),
    );
  }

  // ── Small helper rows ─────────────────────────────────────────────────────

  Widget _metaRow(String label, String val) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _PdfText('$label ', style: _ts(fontSize: 11, color: Colors.black)),
        _PdfText(
          val,
          style: _ts(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Colors.black,
          ),
        ),
      ],
    );
  }

  /// Same table as the PDF's buildReferenceTable, with two sample cards (an
  /// invoice can carry several).
  Widget _referenceTable() {
    final table = referenceTableOf(
      cards: [
        {for (final f in InvoiceReferenceField.values) f: f.sampleValue},
        {for (final f in InvoiceReferenceField.values) f: f.secondSampleValue},
      ],
      selected: widget.referenceFields,
    );
    if (table == null) return const SizedBox.shrink();

    Widget cell(String text, {required bool header}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      child: _PdfText(
        text,
        style: _ts(
          fontSize: header ? 8.5 : 9.5,
          fontWeight: header ? FontWeight.bold : FontWeight.normal,
          color: Colors.black,
        ),
      ),
    );

    return Table(
      border: TableBorder.all(color: Colors.grey.shade300, width: 0.8),
      defaultVerticalAlignment: TableCellVerticalAlignment.top,
      columnWidths: {
        0: const FixedColumnWidth(ReferenceTable.serialWidth),
        for (var i = 0; i < table.flex.length; i++)
          i + 1: FlexColumnWidth(table.flex[i]),
      },
      children: [
        TableRow(
          decoration: BoxDecoration(color: Colors.grey.shade100),
          children: [
            cell(ReferenceTable.serialHeader, header: true),
            for (final h in table.headers) cell(h, header: true),
          ],
        ),
        for (var r = 0; r < table.rows.length; r++)
          TableRow(
            children: [
              cell('${r + 1}', header: false),
              for (final v in table.rows[r]) cell(v, header: false),
            ],
          ),
      ],
    );
  }

  /// Same table as the PDF's buildCaseTable, with a sample case.
  Widget _caseTable() {
    final table = kInvoiceCaseSampleTable;
    Widget cell(String text, {required bool header}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      child: _PdfText(
        text,
        style: _ts(
          fontSize: header ? 8.5 : 9.5,
          fontWeight: header ? FontWeight.bold : FontWeight.normal,
          color: Colors.black,
        ),
      ),
    );

    return Table(
      border: TableBorder.all(color: Colors.grey.shade300, width: 0.8),
      defaultVerticalAlignment: TableCellVerticalAlignment.top,
      columnWidths: {
        for (var i = 0; i < table.flex.length; i++)
          i: FlexColumnWidth(table.flex[i]),
      },
      children: [
        TableRow(
          decoration: BoxDecoration(color: Colors.grey.shade100),
          children: [for (final h in table.headers) cell(h, header: true)],
        ),
        for (final row in table.rows)
          TableRow(children: [for (final v in row) cell(v, header: false)]),
      ],
    );
  }

  /// Same box as the PDF's buildSubjectCard, with a sample subject. Its height
  /// follows the lines of text.
  Widget _subjectCard(Color accentColor) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300, width: 0.8),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PdfText(
            'SUBJECT',
            style: _ts(
              fontSize: 9,
              fontWeight: FontWeight.bold,
              color: accentColor,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 4),
          _PdfText(
            kInvoiceSubjectSample,
            style: _ts(fontSize: 10, color: Colors.black),
          ),
        ],
      ),
    );
  }

  Widget _bankRow(String label, String value) {
    if (value.trim().isEmpty) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 60,
            child: _PdfText(
              label,
              style: _ts(fontSize: 9, color: Colors.black),
            ),
          ),
          Expanded(
            child: _PdfText(
              value,
              style: _ts(
                fontSize: 9,
                fontWeight: FontWeight.w600,
                color: Colors.black,
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool get _hasPaymentUpi =>
      widget.showPaymentUpi && widget.upiId.trim().isNotEmpty;

  bool get _hasPaymentQr => widget.showPaymentQr;

  bool get _hasSignatureImage =>
      widget.showImageSignature &&
      (widget.signatureBytes != null ||
          (widget.signatureUrl != null && widget.signatureUrl!.isNotEmpty));

  bool get _hasPaymentBlock => _hasPaymentUpi || _hasPaymentQr;

  /// Bank details, payment QR and signature along the bottom of the sheet.
  /// Same as the PDF: the QR / UPI sits inside the bank card right of a
  /// vertical divider, and when a large QR / signature would squash the bank
  /// details the card moves onto its own full-width row above the signature.
  Widget _bankPaymentSignatureRow(Color accentColor) {
    final showBank = widget.showBankDetails;
    final showPayment = _hasPaymentBlock;
    final showSignature = widget.enableSignature;
    final paymentWidth = showPayment
        ? (widget.showPaymentQr
              ? paymentBoxWidth(widget.paymentQrSizePercent)
              : 130.0)
        : 0.0;
    final signatureWidth = showSignature
        ? signatureBoxWidth(
            hasImage: _hasSignatureImage,
            percent: widget.signatureSizePercent,
          )
        : 0.0;
    final bankOnOwnRow = bankDetailsOnOwnRow(
      showBankDetails: showBank,
      paymentWidth: paymentWidth,
      signatureWidth: signatureWidth,
    );

    final bankColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PdfText(
          'BANK DETAILS',
          style: _ts(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: accentColor,
          ),
        ),
        const SizedBox(height: 8),
        _bankRow('Bank:', widget.bankName),
        _bankRow('A/C Name:', widget.accountName),
        _bankRow('A/C No:', widget.accountNumber),
        _bankRow('IFSC:', widget.ifscCode),
      ],
    );
    final Widget? bankBox = showBank
        ? Container(
            padding: const EdgeInsets.all(12),
            decoration: _cardDecoration(),
            foregroundDecoration: _cardBorder(),
            child: !showPayment
                ? bankColumn
                // Bank details | divider | QR / UPI, as in the PDF.
                : IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: bankColumn),
                        Container(
                          width: 0.8,
                          margin: const EdgeInsets.symmetric(horizontal: 12),
                          color: Colors.grey.shade400,
                        ),
                        _paymentContent(accentColor),
                      ],
                    ),
                  ),
          )
        : null;
    // Only when bank details are hidden: the QR / UPI in a box of its own.
    final Widget? paymentBox = (!showBank && showPayment)
        ? Container(
            padding: const EdgeInsets.all(12),
            decoration: _cardDecoration(),
            foregroundDecoration: _cardBorder(),
            child: _paymentContent(accentColor),
          )
        : null;
    final Widget? signatureBox = showSignature
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              widget.showImageSignature &&
                      (widget.signatureBytes != null ||
                          (widget.signatureUrl != null &&
                              widget.signatureUrl!.isNotEmpty))
                  ? Container(
                      height: scaledImageSize(45, widget.signatureSizePercent),
                      width: scaledImageSize(140, widget.signatureSizePercent),
                      alignment: Alignment.center,
                      child: widget.signatureBytes != null
                          ? Image.memory(
                              widget.signatureBytes!,
                              fit: BoxFit.contain,
                            )
                          : Image(
                              image: storageImageProvider(widget.signatureUrl!),
                              fit: BoxFit.contain,
                            ),
                    )
                  : const SizedBox(height: 45),
              Container(
                width: scaledImageSize(
                  140,
                  _hasSignatureImage
                      ? widget.signatureSizePercent
                      : kImageSizeDefault,
                ),
                height: 1.2,
                color: Colors.grey.shade400,
                margin: const EdgeInsets.symmetric(vertical: 6),
              ),
              _PdfText(
                widget.signatoryTitle,
                style: _ts(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: Colors.black,
                ),
              ),
              _PdfText(_firmName, style: _ts(fontSize: 9, color: Colors.black)),
            ],
          )
        : null;

    if (bankOnOwnRow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          bankBox!,
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: paymentBox != null && signatureBox != null
                ? MainAxisAlignment.spaceBetween
                : paymentBox != null
                ? MainAxisAlignment.start
                : MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [?paymentBox, ?signatureBox],
          ),
        ],
      );
    }
    return Row(
      mainAxisAlignment: showBank || showPayment
          ? MainAxisAlignment.start
          : MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (bankBox != null) Expanded(child: bankBox),
        if (paymentBox != null) ...[
          if (bankBox != null) const SizedBox(width: 12),
          paymentBox,
          if (bankBox == null && signatureBox != null) const Spacer(),
        ],
        if (signatureBox != null) ...[
          if (bankBox != null || paymentBox != null) const SizedBox(width: 24),
          signatureBox,
        ],
      ],
    );
  }

  BoxDecoration _cardDecoration() => BoxDecoration(
    color: Colors.grey.shade50,
    borderRadius: BorderRadius.circular(4),
  );

  /// The card's border, for `foregroundDecoration`. Borders on the sheet are
  /// painted over the box, never around its content: Flutter's Container
  /// insets its child by the border width, the pdf package's does not, so a
  /// border in `decoration` made each box taller (and the Corporate header's
  /// text 6pt further right) than in the PDF.
  BoxDecoration _cardBorder() => BoxDecoration(
    borderRadius: BorderRadius.circular(4),
    border: Border.all(color: Colors.grey.shade200),
  );

  /// "Scan to pay" content: QR image and/or UPI ID, inside the bank card
  /// right of the divider. [paymentBoxWidth] includes 24pt of padding / divider
  /// gap, so the content itself is 24pt narrower; it grows with the QR.
  Widget _paymentContent(Color accentColor) {
    final hasQrImage =
        widget.paymentQrBytes != null ||
        (widget.paymentQrUrl != null && widget.paymentQrUrl!.isNotEmpty);
    final qrSize = scaledImageSize(84, widget.paymentQrSizePercent);
    return SizedBox(
      width:
          (widget.showPaymentQr
              ? paymentBoxWidth(widget.paymentQrSizePercent)
              : 130) -
          24,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _PdfText(
            _hasPaymentQr ? 'SCAN TO PAY' : 'PAY VIA UPI',
            style: _ts(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              color: accentColor,
            ),
          ),
          if (_hasPaymentQr) ...[
            const SizedBox(height: 8),
            Container(
              width: qrSize,
              height: qrSize,
              color: Colors.white,
              alignment: Alignment.center,
              child: !hasQrImage
                  ? Icon(
                      Icons.qr_code_2_rounded,
                      size: qrSize * 64 / 84,
                      color: Colors.black,
                    )
                  : widget.paymentQrBytes != null
                  ? Image.memory(widget.paymentQrBytes!, fit: BoxFit.contain)
                  : Image(
                      image: storageImageProvider(widget.paymentQrUrl!),
                      fit: BoxFit.contain,
                    ),
            ),
          ],
          if (_hasPaymentUpi) ...[
            const SizedBox(height: 8),
            _PdfText('UPI ID', style: _ts(fontSize: 9, color: Colors.black)),
            _PdfText(
              widget.upiId.trim(),
              textAlign: TextAlign.center,
              style: _ts(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: Colors.black,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _lineItem(
    String index,
    String desc,
    String qty,
    String rate,
    String discount,
    String amt,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      // Over the row, as in the PDF (see _cardBorder).
      foregroundDecoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Colors.grey.shade200, width: 0.5),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: _PdfText(
              index,
              style: _ts(fontSize: 11, color: Colors.black),
            ),
          ),
          Expanded(
            flex: 9,
            child: _PdfText(
              desc,
              style: _ts(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: Colors.black,
              ),
            ),
          ),
          if (widget.showQtyColumn)
            Expanded(
              flex: 3,
              child: _PdfText(
                qty,
                textAlign: TextAlign.center,
                style: _ts(fontSize: 11, color: Colors.black),
              ),
            ),
          Expanded(
            flex: 4,
            child: _PdfText(
              rate,
              textAlign: TextAlign.center,
              style: _ts(fontSize: 11, color: Colors.black),
            ),
          ),
          if (widget.showDiscountColumn)
            Expanded(
              flex: 4,
              child: _PdfText(
                discount == '0.00' ? '-' : discount,
                textAlign: TextAlign.center,
                style: _ts(fontSize: 11, color: Colors.black),
              ),
            ),
          Expanded(
            flex: 5,
            child: _PdfText(
              '₹ $amt',
              textAlign: TextAlign.right,
              style: _ts(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Colors.black,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _totalRow(String label, String value, bool isBold, {Color? color}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _PdfText(
          label,
          style: _ts(
            fontSize: isBold ? 13 : 11,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
            color: (isBold ? color : null) ?? Colors.black,
          ),
        ),
        _PdfText(
          value,
          style: _ts(
            fontSize: isBold ? 14 : 11,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
            color: (isBold ? color : null) ?? Colors.black,
          ),
        ),
      ],
    );
  }

  // ── Template headers ──────────────────────────────────────────────────────

  Widget _headerProfessional(Color accentColor) {
    return Container(
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: accentColor,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                if (widget.showLogo) ...[
                  _logoWidget(accentColor, true),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _PdfText(
                        _firmName.toUpperCase(),
                        style: _ts(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      _PdfText(
                        _firmAddress,
                        style: _ts(fontSize: 10, color: Colors.white),
                      ),
                      _PdfText(
                        'Email: $_firmEmail',
                        style: _ts(fontSize: 10, color: Colors.white),
                      ),
                      _PdfText(
                        'Phone: $_firmPhone',
                        style: _ts(fontSize: 10, color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          _PdfText(
            'INVOICE',
            style: _ts(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _headerBold(Color accentColor) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
            decoration: BoxDecoration(
              color: accentColor,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(4),
                topRight: Radius.circular(4),
              ),
            ),
            child: _PdfText(
              'INVOICE',
              style: _ts(
                fontSize: 30,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
            color: accentColor.withValues(alpha: 0.12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      if (widget.showLogo) ...[
                        _logoWidget(accentColor, false),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _PdfText(
                              _firmName,
                              style: _ts(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Colors.black,
                              ),
                            ),
                            _PdfText(
                              _firmAddress,
                              style: _ts(fontSize: 9, color: Colors.black),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _PdfText(
                      _firmEmail,
                      style: _ts(fontSize: 9, color: Colors.black),
                    ),
                    _PdfText(
                      _firmPhone,
                      style: _ts(fontSize: 9, color: Colors.black),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _headerElegant(Color accentColor) {
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (widget.showLogo) ...[
            Center(child: _logoWidget(accentColor, false)),
            const SizedBox(height: 10),
          ],
          _PdfText(
            _firmName.toUpperCase(),
            textAlign: TextAlign.center,
            style: _ts(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: accentColor,
              letterSpacing: 3.0,
            ),
          ),
          const SizedBox(height: 4),
          _PdfText(
            _firmAddress,
            textAlign: TextAlign.center,
            style: _ts(fontSize: 9, color: Colors.black),
          ),
          _PdfText(
            '$_firmEmail  \u2022  $_firmPhone',
            textAlign: TextAlign.center,
            style: _ts(fontSize: 9, color: Colors.black),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: Divider(color: accentColor, thickness: 1.5)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: _PdfText(
                  'INVOICE',
                  style: _ts(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: accentColor,
                    letterSpacing: 4.0,
                  ),
                ),
              ),
              Expanded(child: Divider(color: accentColor, thickness: 1.5)),
            ],
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _headerCorporate(Color accentColor) {
    // Same box as the PDF: a 6pt accent left border and 1pt light borders on
    // the other sides, with the corners clipped.
    final lightBorder = BorderSide(color: accentColor.withValues(alpha: 0.2));
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Container(
          // Over the box, as in the PDF (see _cardBorder).
          foregroundDecoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: accentColor, width: 6),
              top: lightBorder,
              right: lightBorder,
              bottom: lightBorder,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.showLogo) ...[
                        _logoWidget(accentColor, false),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _PdfText(
                              _firmName,
                              style: _ts(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.black,
                              ),
                            ),
                            const SizedBox(height: 3),
                            _PdfText(
                              _firmAddress,
                              style: _ts(fontSize: 9, color: Colors.black),
                            ),
                            _PdfText(
                              _firmEmail,
                              style: _ts(fontSize: 9, color: Colors.black),
                            ),
                            _PdfText(
                              _firmPhone,
                              style: _ts(fontSize: 9, color: Colors.black),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _PdfText(
                      'INVOICE',
                      style: _ts(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: accentColor,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _headerClassicMinimalist(Color accentColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.showLogo) ...[
                    _logoWidget(accentColor, false),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _PdfText(
                          _firmName,
                          style: _ts(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.black,
                          ),
                        ),
                        const SizedBox(height: 4),
                        _PdfText(
                          _firmAddress,
                          style: _ts(fontSize: 10, color: Colors.black),
                        ),
                        _PdfText(
                          'Email: $_firmEmail',
                          style: _ts(fontSize: 10, color: Colors.black),
                        ),
                        _PdfText(
                          'Phone: $_firmPhone',
                          style: _ts(fontSize: 10, color: Colors.black),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            _PdfText(
              'INVOICE',
              style: _ts(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: accentColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Divider(color: accentColor.withValues(alpha: 0.3), thickness: 1.5),
        const SizedBox(height: 8),
      ],
    );
  }

  // ── Main build ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final accentColor = widget.selectedAccentColor;
    const double grandTotal = 25000.00 - 1000.00 - 250.00;

    final tableHeaderColor =
        widget.selectedTemplate == 'Minimalist' ||
            widget.selectedTemplate == 'Elegant'
        ? Colors.transparent
        : widget.selectedTemplate == 'Bold'
        ? accentColor
        : widget.selectedTemplate == 'Corporate'
        ? accentColor.withValues(alpha: 0.15)
        : accentColor.withValues(alpha: 0.1);

    final tableHeaderTextColor = widget.selectedTemplate == 'Bold'
        ? Colors.white
        : accentColor;

    const pageWidth = InvoiceLayoutPreview.pageWidth;
    const pageHeight = InvoiceLayoutPreview.pageHeight;
    return Center(
      child: SizedBox(
        width: pageWidth * widget.scale,
        height: pageHeight * widget.scale,
        child: Transform.scale(
          scale: widget.scale,
          alignment: Alignment.topLeft,
          child: OverflowBox(
            minWidth: pageWidth,
            maxWidth: pageWidth,
            minHeight: pageHeight,
            maxHeight: pageHeight,
            alignment: Alignment.topLeft,
            // The sheet is exactly one A4 page: no Card margin, and the
            // device text size must not enlarge the printed text.
            child: MediaQuery.withNoTextScaling(
              child: Card(
                margin: EdgeInsets.zero,
                elevation: 8,
                shadowColor: Colors.black26,
                color: Colors.white,
                surfaceTintColor: Colors.transparent,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(4)),
                ),
                child: Container(
                  width: pageWidth,
                  height: pageHeight,
                  // Same margin as the PDF's MultiPage.
                  padding: const EdgeInsets.all(32),
                  child: Theme(
                    data: ThemeData(
                      textTheme: TextTheme(
                        bodyLarge: _ts(color: Colors.black),
                        bodyMedium: _ts(color: Colors.black),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // ── Header ──────────────────────────────────────────────────
                        if (widget.selectedTemplate == 'Professional')
                          _headerProfessional(accentColor)
                        else if (widget.selectedTemplate == 'Bold')
                          _headerBold(accentColor)
                        else if (widget.selectedTemplate == 'Elegant')
                          _headerElegant(accentColor)
                        else if (widget.selectedTemplate == 'Corporate')
                          _headerCorporate(accentColor)
                        else
                          _headerClassicMinimalist(accentColor),
                        const SizedBox(height: 8),

                        // ── Bill-to + metadata ───────────────────────────────────────
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _PdfText(
                                    'BILLED TO:',
                                    style: _ts(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.black,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  _PdfText(
                                    'Supreme Agro Industries',
                                    style: _ts(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.black,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 240,
                                    ),
                                    child: _PdfText(
                                      '72, Industrial Area, Sector 5, Gurugram, Haryana, 122001',
                                      style: _ts(
                                        fontSize: 11,
                                        color: Colors.black,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                _metaRow('Invoice No:', widget.invoiceNumber),
                                const SizedBox(height: 4),
                                _metaRow('Date of Issue:', '26 May, 2026'),
                                const SizedBox(height: 4),
                                _metaRow('Invoice Type:', 'Cash'),
                                if (_gstNumber != null) ...[
                                  const SizedBox(height: 4),
                                  _metaRow('GST No:', _gstNumber!),
                                ],
                                if (_panNumber != null) ...[
                                  const SizedBox(height: 4),
                                  _metaRow('PAN No:', _panNumber!),
                                ],
                              ],
                            ),
                          ],
                        ),
                        // ── Subject, then the reference table below ───────────────────
                        // The subject has no layout switch: a real invoice
                        // prints it only when it has one, the preview always
                        // shows a sample so its place is visible.
                        const SizedBox(height: 14),
                        _subjectCard(accentColor),
                        // Like the subject: a real invoice prints it only
                        // when tagged to a case, the preview shows a sample.
                        const SizedBox(height: 8),
                        _caseTable(),
                        if (widget.showReferenceDetails &&
                            widget.referenceFields.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          _referenceTable(),
                        ],
                        const SizedBox(height: 14),

                        // ── Items table header ────────────────────────────────────────
                        Container(
                          padding: const EdgeInsets.symmetric(
                            vertical: 8,
                            horizontal: 8,
                          ),
                          decoration: BoxDecoration(
                            color: tableHeaderColor,
                            borderRadius: widget.selectedTemplate == 'Bold'
                                ? BorderRadius.circular(3)
                                : null,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: _PdfText(
                                  'Sl. No.',
                                  style: _ts(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: tableHeaderTextColor,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 9,
                                child: _PdfText(
                                  'Service Description',
                                  style: _ts(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: tableHeaderTextColor,
                                  ),
                                ),
                              ),
                              if (widget.showQtyColumn)
                                Expanded(
                                  flex: 3,
                                  child: _PdfText(
                                    'Qty',
                                    textAlign: TextAlign.center,
                                    style: _ts(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: tableHeaderTextColor,
                                    ),
                                  ),
                                ),
                              Expanded(
                                flex: 4,
                                child: _PdfText(
                                  'Rate',
                                  textAlign: TextAlign.center,
                                  style: _ts(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: tableHeaderTextColor,
                                  ),
                                ),
                              ),
                              if (widget.showDiscountColumn)
                                Expanded(
                                  flex: 4,
                                  child: _PdfText(
                                    'Discount %',
                                    textAlign: TextAlign.center,
                                    style: _ts(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: tableHeaderTextColor,
                                    ),
                                  ),
                                ),
                              Expanded(
                                flex: 5,
                                child: _PdfText(
                                  'Amount',
                                  textAlign: TextAlign.right,
                                  style: _ts(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: tableHeaderTextColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.selectedTemplate == 'Minimalist' ||
                            widget.selectedTemplate == 'Elegant' ||
                            widget.selectedTemplate == 'Corporate')
                          Divider(color: Colors.grey.shade300, height: 1),
                        const SizedBox(height: 8),

                        // ── Line items ───────────────────────────────────────────────
                        _lineItem(
                          '1',
                          'High Court Legal Representation Fee',
                          '1',
                          '15,000.00',
                          '20',
                          '15,000.00',
                        ),
                        _lineItem(
                          '2',
                          'Legal Drafting & Consultation (Contracts)',
                          '2',
                          '5,000.00',
                          '30',
                          '10,000.00',
                        ),

                        // Like the PDF, the totals/terms and bank/signature
                        // block sits at the bottom, right above the footer.
                        const Spacer(),

                        Divider(color: Colors.grey.shade300, thickness: 1),
                        const SizedBox(height: 12),

                        // ── Totals + Terms ───────────────────────────────────────────
                        Row(
                          mainAxisAlignment: widget.showTerms
                              ? MainAxisAlignment.spaceBetween
                              : MainAxisAlignment.end,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (widget.showTerms) ...[
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _PdfText(
                                      'Terms & Conditions:',
                                      style: _ts(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.black,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    _PdfText(
                                      widget.termsText,
                                      lineSpacing: 1.4,
                                      style: _ts(
                                        fontSize: 9,
                                        color: Colors.black,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 24),
                            ],
                            SizedBox(
                              width: 200,
                              child: Column(
                                children: [
                                  _totalRow('Subtotal', '₹ 25,000.00', false),
                                  const SizedBox(height: 6),
                                  _totalRow('Discount', '- ₹ 1,000.00', false),
                                  const SizedBox(height: 6),
                                  _totalRow('TDS (10%)', '- ₹ 250.00', false),
                                  const SizedBox(height: 6),
                                  Divider(color: Colors.grey.shade300),
                                  const SizedBox(height: 6),
                                  _totalRow(
                                    'Grand Total',
                                    // Grouped like the PDF (₹ 23,750.00).
                                    NumberFormat.currency(
                                      locale: 'en_IN',
                                      symbol: '₹ ',
                                    ).format(grandTotal).trim(),
                                    true,
                                    color: accentColor,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // ── Bank + Signature ─────────────────────────────────────────
                        if (widget.showBankDetails ||
                            _hasPaymentBlock ||
                            widget.enableSignature)
                          _bankPaymentSignatureRow(accentColor),

                        // ── Footer: the PDF's fixed 16pt "Continue to page"
                        // slot (empty on the last page), then the Avdok line.
                        const SizedBox(height: 16),
                        if (widget.showAdvokAdd) ...[
                          Divider(color: Colors.grey.shade200, thickness: 0.8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _PdfText(
                                'Powered by ',
                                style: _ts(fontSize: 8, color: Colors.black),
                              ),
                              _PdfText(
                                'Avdok',
                                style: _ts(
                                  fontSize: 8,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.black,
                                ),
                              ),
                              _PdfText(
                                ' — Smart Legal Practice Management',
                                style: _ts(fontSize: 8, color: Colors.black),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The sheet's text, laid out the way the pdf package lays out the PDF's.
///
/// [style] comes from _ts: its height is the PDF font's line height.
/// - The PDF's built-in fonts only cover Latin-1; it draws any other
///   character (₹, —, •, curly quotes, Indian scripts, ...) with the Noto
///   Sans fallback, which makes the line holding it taller. Those runs get
///   Noto's line height here, so the same lines grow.
/// - The letter spacing is always set: a null one inherits the app theme's
///   body style (Material's 0.25) from the Card, which made every line ~5%
///   wider than the PDF's, so text wrapped earlier.
/// - The box takes the PDF's height for the text, not Flutter's (see
///   _RenderPdfParagraph).
class _PdfText extends StatelessWidget {
  const _PdfText(
    this.data, {
    required this.style,
    this.textAlign,
    this.lineSpacing = 0,
  });

  final String data;
  final TextStyle style;
  final TextAlign? textAlign;

  /// Extra points between wrapped lines, like pw.TextStyle.lineSpacing.
  final double lineSpacing;

  /// Noto Sans ascent - descent (pdf 3.12 TtfFont metrics).
  static const double _fallbackLineHeight = 1.362;

  /// Whether the PDF draws [rune] with the fallback font: anything outside
  /// Latin-1, except the characters the pdf package treats as spaces.
  static bool _isFallback(int rune) =>
      rune > 0xFF &&
      rune != 0x1680 &&
      !(rune >= 0x2000 && rune <= 0x200A) &&
      rune != 0x202F &&
      rune != 0x205F &&
      rune != 0x3000;

  /// [data] in runs of Latin-1 text and of fallback characters, each with its
  /// line height, at [scale] times the size.
  TextSpan _span(double scale) {
    final size = style.fontSize ?? 14;
    final extra = lineSpacing / size;
    final base = style.copyWith(
      fontSize: size * scale,
      height: style.height == null ? null : style.height! + extra,
      letterSpacing: (style.letterSpacing ?? 0) * scale,
    );
    final fallback = TextStyle(
      height: math.max(_fallbackLineHeight, style.height ?? 0) + extra,
    );

    final runs = <TextSpan>[];
    final run = StringBuffer();
    var runIsFallback = false;
    for (final rune in data.runes) {
      final isFallback = _isFallback(rune);
      if (isFallback != runIsFallback && run.isNotEmpty) {
        runs.add(
          TextSpan(text: '$run', style: runIsFallback ? fallback : null),
        );
        run.clear();
      }
      runIsFallback = isFallback;
      run.writeCharCode(rune);
    }
    if (run.isNotEmpty) {
      runs.add(TextSpan(text: '$run', style: runIsFallback ? fallback : null));
    }
    // Plain text as one span: an empty one still takes a line.
    return runs.any((r) => r.style != null)
        ? TextSpan(style: base, children: runs)
        : TextSpan(text: data, style: base);
  }

  @override
  Widget build(BuildContext context) {
    return _PdfParagraph(
      // The same text, inheriting the same style as the Text, to measure.
      measure: TextSpan(
        style: DefaultTextStyle.of(context).style,
        children: [_span(_RenderPdfParagraph.measureScale)],
      ),
      textAlign: textAlign ?? TextAlign.start,
      textDirection: Directionality.of(context),
      child: Text.rich(_span(1), textAlign: textAlign),
    );
  }
}

class _PdfParagraph extends SingleChildRenderObjectWidget {
  const _PdfParagraph({
    required this.measure,
    required this.textAlign,
    required this.textDirection,
    required super.child,
  });

  final TextSpan measure;
  final TextAlign textAlign;
  final TextDirection textDirection;

  @override
  _RenderPdfParagraph createRenderObject(BuildContext context) =>
      _RenderPdfParagraph(measure, textAlign, textDirection);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPdfParagraph renderObject,
  ) {
    renderObject
      ..measure = measure
      ..textAlign = textAlign
      ..textDirection = textDirection;
  }
}

/// Paints its Text child as is, but at the height the PDF gives the text,
/// moved so its first baseline sits where the PDF's does.
///
/// Flutter rounds the height of every line of text to whole logical pixels
/// (the extra goes above the baseline), and the sheet is laid out at
/// 1 pt = 1 px: each line came out up to 0.5 pt taller than the PDF's and
/// the content drifted down the page by several points. The height is
/// measured on a copy of the text [measureScale] times larger, where that
/// rounding is as much smaller. Only the measurement is scaled: drawing
/// scaled-down text made Impeller misplace glyphs at small zoom levels.
class _RenderPdfParagraph extends RenderShiftedBox {
  _RenderPdfParagraph(
    TextSpan measure,
    TextAlign textAlign,
    TextDirection textDirection,
  ) : _painter = TextPainter(
        text: measure,
        textAlign: textAlign,
        textDirection: textDirection,
      ),
      super(null);

  static const double measureScale = 8;

  final TextPainter _painter;

  set measure(TextSpan value) {
    if (_painter.text == value) return;
    _painter.text = value;
    markNeedsLayout();
  }

  set textAlign(TextAlign value) {
    if (_painter.textAlign == value) return;
    _painter.textAlign = value;
    markNeedsLayout();
  }

  set textDirection(TextDirection value) {
    if (_painter.textDirection == value) return;
    _painter.textDirection = value;
    markNeedsLayout();
  }

  TextPainter _measured(double maxWidth) =>
      _painter..layout(maxWidth: maxWidth * measureScale);

  double _pdfHeight(double maxWidth) =>
      _measured(maxWidth).height / measureScale;

  double _pdfBaseline(double maxWidth) =>
      _measured(
        maxWidth,
      ).computeDistanceToActualBaseline(TextBaseline.alphabetic) /
      measureScale;

  @override
  double computeMinIntrinsicHeight(double width) => _pdfHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _pdfHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    return constraints.constrain(
      Size(
        child.getDryLayout(constraints).width,
        _pdfHeight(constraints.maxWidth),
      ),
    );
  }

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => child == null ? null : _pdfBaseline(constraints.maxWidth);

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    final baseline =
        child.getDistanceToBaseline(TextBaseline.alphabetic, onlyReal: true) ??
        0;
    (child.parentData! as BoxParentData).offset = Offset(
      0,
      _pdfBaseline(constraints.maxWidth) - baseline,
    );
    size = constraints.constrain(
      Size(child.size.width, _pdfHeight(constraints.maxWidth)),
    );
  }

  @override
  void dispose() {
    _painter.dispose();
    super.dispose();
  }
}
