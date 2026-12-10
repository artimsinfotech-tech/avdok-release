import '../../../services/image_cache/storage_image_cache.dart';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../database/database.dart';
import '../../../../database/sync_to_drift_and_subscribe.dart';
import '../../../../Global/widgets/file_viewer.dart' show resolveStorageUrl;
import '../../../../services/digital_signature/pdf_signer.dart';
import '../../../../services/globals.dart';
import '../Common/bank_accounts.dart';
import '../Common/image_size.dart';
import '../../Accounts/Invoice/Common/invoice_reference_details.dart';

/// Case-details table of the case [invoice] is tagged to (null when it is not
/// tagged, or the case cannot be found). Under partial sync the case may not
/// be on this device yet, so it is fetched first.
Future<ReferenceTable?> _caseTableOf(Invoice invoice) async {
  final caseId = invoice.caseId;
  if (caseId == null || caseId.isEmpty) return null;
  try {
    final db = AppDatabase.instance;
    Future<Case?> load() => (db.select(
      db.cases,
    )..where((t) => t.id.equals(caseId))).getSingleOrNull();
    var c = await load();
    if (c == null) {
      await SyncOnDemand.ensureRows('cases', [caseId]);
      c = await load();
    }
    if (c == null) return null;
    final ids = {
      if (c.courtProceeding == 'Applicant') c.applicantClientId,
      if (c.courtProceeding == 'Respondent') c.respondentClientId,
    }.whereType<String>().toList();
    final names = <String, String?>{};
    if (ids.isNotEmpty) {
      for (final cl in await (db.select(
        db.clients,
      )..where((t) => t.id.isIn(ids))).get()) {
        names[cl.id] = cl.name;
      }
    }
    return caseDetailsTableOfCase(c, (id) => id == null ? null : names[id]);
  } catch (e) {
    debugPrint('Invoice PDF: could not load the tagged case: $e');
    return null;
  }
}

/// Generates an actual PDF document from real invoice data.
/// Uses [invoice_settings] from the local Drift database for layout/styling.
/// If any override parameters are passed, they will take precedence (useful for live UI previews).
Future<Uint8List> generateInvoicePdf({
  required Invoice invoice,
  required Client client,
  // Optional preview overrides (to test layout changes in real-time)
  String? overrideTemplate,
  Color? overrideAccentColor,
  String? overrideFontFamily,
  bool? overrideShowLogo,
  bool? overrideUseCustomLogo,
  String? overrideCustomLogoUrl,
  Uint8List? overrideLogoBytes,
  bool? overrideUseCustomFirmName,
  String? overrideCustomFirmName,
  bool? overrideUseCustomAddress,
  String? overrideCustomAddress,
  bool? overrideUseCustomEmail,
  String? overrideCustomEmail,
  bool? overrideUseCustomPhone,
  String? overrideCustomPhone,
  bool? overrideShowTerms,
  String? overrideTermsText,
  bool? overrideShowBankDetails,
  String? overrideBankName,
  String? overrideAccountName,
  String? overrideAccountNumber,
  String? overrideIfscCode,
  String? overrideUpiId,
  bool? overrideShowPaymentUpi,
  bool? overrideShowPaymentQr,
  String? overridePaymentQrUrl,
  Uint8List? overridePaymentQrBytes,
  bool? overrideEnableSignature,
  bool? overrideShowImageSignature,
  String? overrideSignatureUrl,
  Uint8List? overrideSignatureBytes,
  String? overrideSignatoryTitle,
  bool? overrideShowAdvokAdd,
  bool? overrideUseCustomGst,
  String? overrideCustomGst,
  bool? overrideShowPanNumber,
  bool? overrideUseCustomPan,
  String? overrideCustomPan,
  bool? overrideShowQtyColumn,
  bool? overrideShowDiscountColumn,
  int? overrideLogoSizePercent,
  int? overrideSignatureSizePercent,
  int? overridePaymentQrSizePercent,
  bool? overrideShowReferenceDetails,
  Set<InvoiceReferenceField>? overrideReferenceFields,
  // Signs the PDF with a DSC token at the signature area (desktop, admin).
  DscPdfSigner? digitalSigner,
}) async {
  final db = AppDatabase.instance;
  final firmId = invoice.firmId;

  // 1. Fetch settings from local DB if not overridden
  InvoiceSetting? settings;
  if (firmId != null) {
    try {
      final records =
          await (db.select(db.invoiceSettings)
                ..where(
                  (t) => Expression.and([
                    t.firmId.equals(firmId),
                    t.rowDeleted.equals(false),
                  ]),
                )
                ..limit(1))
              .get();
      if (records.isNotEmpty) {
        settings = records.first;
      }
    } catch (e) {
      debugPrint('Error fetching invoice settings: $e');
    }
  }

  // 2. Fetch firm details
  Firm? firmRecord;
  if (firmId != null) {
    try {
      firmRecord = await (db.select(
        db.firms,
      )..where((t) => t.id.equals(firmId))).getSingleOrNull();
    } catch (e) {
      debugPrint('Error fetching firm details: $e');
    }
  }

  // 3. Resolve active parameters (override > database > fallback)
  final String selectedTemplate =
      overrideTemplate ?? settings?.templateType ?? 'Classic';

  // Parse color hex from DB
  Color accentColorVal = const Color(0xFF1E3A8A); // Default deep blue
  if (overrideAccentColor != null) {
    accentColorVal = overrideAccentColor;
  } else if (settings?.color != null && settings!.color!.trim().isNotEmpty) {
    try {
      String hex = settings.color!.trim().replaceFirst('#', '');
      if (hex.length == 6) {
        hex = 'FF$hex';
      }
      accentColorVal = Color(int.parse(hex, radix: 16));
    } catch (_) {}
  }
  final PdfColor accentColor = PdfColor.fromInt(accentColorVal.toARGB32());

  final String fontFamily = overrideFontFamily ?? settings?.font ?? 'Inter';

  // Noto Sans loaded as Unicode fallback for ₹ and other symbols
  final pw.Font notoSans = await PdfGoogleFonts.notoSansRegular();
  final pw.Font notoSansBold = await PdfGoogleFonts.notoSansBold();

  // Resolving fonts matching the family category
  pw.Font fontNormal;
  pw.Font fontBold;
  pw.Font fontItalic;
  pw.Font fontBoldItalic;

  switch (fontFamily) {
    case 'Playfair Display':
    case 'Lora':
    case 'Merriweather':
      fontNormal = pw.Font.times();
      fontBold = pw.Font.timesBold();
      fontItalic = pw.Font.timesItalic();
      fontBoldItalic = pw.Font.timesBoldItalic();
      break;
    case 'Roboto Mono':
      fontNormal = pw.Font.courier();
      fontBold = pw.Font.courierBold();
      fontItalic = pw.Font.courierOblique();
      fontBoldItalic = pw.Font.courierBoldOblique();
      break;
    default:
      fontNormal = pw.Font.helvetica();
      fontBold = pw.Font.helveticaBold();
      fontItalic = pw.Font.helveticaOblique();
      fontBoldItalic = pw.Font.helveticaBoldOblique();
      break;
  }

  // Firm Info
  final bool showLogo = overrideShowLogo ?? settings?.showFirmLogo ?? true;
  final bool useCustomLogo =
      overrideUseCustomLogo ?? (settings?.logoSource == 'Custom');
  final String? customLogoUrl =
      overrideCustomLogoUrl ?? settings?.customLogoUrl;
  final Uint8List? logoBytes = overrideLogoBytes;
  // Image sizes (percent of default), set with the +/- controls in the layout.
  final int logoSize = normalizeImageSize(
    overrideLogoSizePercent ?? settings?.logoSizePercent,
  );
  final int signatureSize = normalizeImageSize(
    overrideSignatureSizePercent ?? settings?.signatureSizePercent,
  );
  final double logoPx = scaledImageSize(42, logoSize);

  final bool useCustomFirmName =
      overrideUseCustomFirmName ?? (settings?.firmNameSource == 'Custom');
  final String firmName = useCustomFirmName
      ? (overrideCustomFirmName ??
            settings?.customFirmName ??
            'Avdok Law Offices')
      : (firmRecord?.firmName ??
            Globals.firmDetails?.firmName ??
            'Avdok Law Offices');

  final bool useCustomEmail =
      overrideUseCustomEmail ?? (settings?.firmEmailSource == 'Custom');
  final String firmEmail = useCustomEmail
      ? (overrideCustomEmail ??
            settings?.customFirmEmail ??
            'contact@advoklaw.com')
      : (Globals.userDetails?.email ?? 'contact@advoklaw.com');

  final bool useCustomPhone =
      overrideUseCustomPhone ?? (settings?.firmPhoneNumberSource == 'Custom');
  final String firmPhone = useCustomPhone
      ? (overrideCustomPhone ??
            settings?.customFirmPhoneNumber ??
            '+91 98765 43210')
      : (Globals.userDetails?.phoneNumber ?? '+91 98765 43210');

  final bool useCustomAddress =
      overrideUseCustomAddress ?? (settings?.firmAddressSource == 'Custom');
  String firmAddress = '404 Court Complex, New Delhi, Delhi 110001';
  if (useCustomAddress) {
    firmAddress =
        overrideCustomAddress ?? settings?.customFirmAddress ?? firmAddress;
  } else if (firmRecord != null) {
    final parts = [
      if (firmRecord.landmark != null && firmRecord.landmark!.trim().isNotEmpty)
        firmRecord.landmark!.trim(),
      if (firmRecord.city != null && firmRecord.city!.trim().isNotEmpty)
        firmRecord.city!.trim(),
      if (firmRecord.state != null && firmRecord.state!.trim().isNotEmpty)
        firmRecord.state!.trim(),
      if (firmRecord.pincode != null && firmRecord.pincode!.trim().isNotEmpty)
        firmRecord.pincode!.trim(),
    ];
    if (parts.isNotEmpty) {
      firmAddress = parts.join(', ');
    }
  } else {
    final firm = Globals.firmDetails;
    if (firm != null) {
      final parts = [
        if (firm.landmark != null && firm.landmark!.trim().isNotEmpty)
          firm.landmark!.trim(),
        if (firm.city != null && firm.city!.trim().isNotEmpty)
          firm.city!.trim(),
        if (firm.state != null && firm.state!.trim().isNotEmpty)
          firm.state!.trim(),
        if (firm.pincode != null && firm.pincode!.trim().isNotEmpty)
          firm.pincode!.trim(),
      ];
      if (parts.isNotEmpty) {
        firmAddress = parts.join(', ');
      }
    }
  }

  // Content toggles
  final bool showTerms =
      overrideShowTerms ?? settings?.showTermsAndCondition ?? true;
  final String termsText =
      overrideTermsText ??
      settings?.termsAndConditionData ??
      'Thank you for your business.';

  final bool showBankDetails =
      overrideShowBankDetails ?? settings?.showBankDetails ?? true;
  // Which bank account is printed: an explicit override (live preview) >
  // the copy frozen on this invoice when it was saved > the layout's default
  // account > the legacy single-account columns.
  // The account also brings its own payment QR / UPI. Copies / accounts
  // saved before QR and UPI moved into the account fall back to the
  // firm-wide settings.
  final PaymentFallback legacyPayment = PaymentFallback(
    upiId: settings?.upiId ?? '',
    showUpi: settings?.showPaymentUpi ?? false,
    showQr: settings?.showPaymentQr ?? false,
    qrUrl: settings?.paymentQrUrl,
    qrSizePercent: normalizeImageSize(settings?.paymentQrSizePercent),
  );
  final BankAccountData? invoiceBank = parseBankSnapshot(
    invoice.bankDetails,
    fallback: legacyPayment,
  );
  final BankAccountData? layoutBank = defaultBankAccount(
    parseBankAccounts(
      settings?.bankAccounts,
      legacyBankName: settings?.bankName,
      legacyAccountHolderName: settings?.accountHolderName,
      legacyAccountNumber: settings?.accountNumber,
      legacyIfscCode: settings?.ifscCode,
      legacyPayment: legacyPayment,
    ),
  );
  final BankAccountData? bank = invoiceBank ?? layoutBank;
  final String bankName = overrideBankName ?? bank?.bankName ?? '';
  final String accountName =
      overrideAccountName ?? bank?.accountHolderName ?? '';
  final String accountNumber =
      overrideAccountNumber ?? bank?.accountNumber ?? '';
  final String ifscCode = overrideIfscCode ?? bank?.ifscCode ?? '';
  // Payment QR / UPI of that same account.
  final String upiId = overrideUpiId ?? bank?.upiId ?? legacyPayment.upiId;
  final bool showPaymentUpi =
      (overrideShowPaymentUpi ?? bank?.showUpi ?? legacyPayment.showUpi) &&
      upiId.trim().isNotEmpty;
  final bool showPaymentQrSetting =
      overrideShowPaymentQr ?? bank?.showQr ?? legacyPayment.showQr;
  final String? paymentQrUrl =
      overridePaymentQrUrl ?? (bank != null ? bank.qrUrl : legacyPayment.qrUrl);
  final int paymentQrSize = normalizeImageSize(
    overridePaymentQrSizePercent ??
        bank?.qrSizePercent ??
        legacyPayment.qrSizePercent,
  );

  // Signature
  // A digitally signed invoice always shows the signature area: that is
  // where the signature field sits.
  final bool enableSignature =
      digitalSigner != null ||
      (overrideEnableSignature ?? settings?.showSignatureArea ?? true);
  final bool showImageSignature =
      overrideShowImageSignature ?? settings?.showImageSignature ?? false;
  final String? signatureUrl = overrideSignatureUrl ?? settings?.signatureUrl;
  final Uint8List? signatureBytes = overrideSignatureBytes;
  final String signatoryTitle =
      overrideSignatoryTitle ??
      settings?.signatoryTitel ??
      'Authorized Signatory';

  final bool showAdvokAdd =
      overrideShowAdvokAdd ?? settings?.showAdvokAdd ?? true;

  // Line-item table columns
  final bool showQtyColumn =
      overrideShowQtyColumn ?? settings?.showQtyColumn ?? true;
  final bool showDiscountSetting =
      overrideShowDiscountColumn ?? settings?.showDiscountColumn ?? true;

  // Reference details card (file number, loan account, ...): only the fields
  // selected in settings that this invoice has a value for.
  final bool showReferenceDetails =
      overrideShowReferenceDetails ?? settings?.showReferenceDetails ?? true;
  // Table of the invoice's reference cards (it may carry several): one row
  // per card with a serial number, one column per selected field.
  final ReferenceTable? referenceTable = showReferenceDetails
      ? referenceTableOf(
          cards: referenceCardsOf(invoice),
          selected:
              overrideReferenceFields ??
              ReferenceFieldSelection.parse(settings?.referenceDetailFields),
        )
      : null;

  // Subject: printed above the reference table, only when this invoice has
  // one (independent of the reference-details setting).
  final String? subjectText = cleanInvoiceSubject(invoice.subject);

  // Case the invoice is tagged to: a one-row details table below the subject.
  final ReferenceTable? caseTable = await _caseTableOf(invoice);

  final bool useCustomGst =
      overrideUseCustomGst ?? (settings?.gstNumberSource == 'Custom');
  final String? rawGst =
      overrideCustomGst ??
      (useCustomGst ? settings?.gstNumber : null) ??
      Globals.firmDetails?.gstNumber;
  final String? gstNumber = (rawGst?.trim().isEmpty ?? true)
      ? null
      : rawGst!.trim();

  // The layout's Show PAN switch is the master. When the layout asks per
  // invoice, the answer saved with this invoice decides (unset = show).
  final bool showPanNumber =
      overrideShowPanNumber ??
      ((settings?.showPanNumber ?? false) && (invoice.showPanNumber ?? true));
  final bool useCustomPan =
      overrideUseCustomPan ?? (settings?.panNoSource == 'Custom');
  final String? rawPan =
      overrideCustomPan ??
      (useCustomPan ? settings?.panNumber : null) ??
      Globals.firmDetails?.pancardNumber;
  final String? panNumber = (!showPanNumber || (rawPan?.trim().isEmpty ?? true))
      ? null
      : rawPan!.trim();

  // 4. Download / Parse images
  pw.MemoryImage? logoImage;
  if (showLogo) {
    if (logoBytes != null) {
      logoImage = pw.MemoryImage(logoBytes);
    } else if (useCustomLogo &&
        customLogoUrl != null &&
        customLogoUrl.isNotEmpty) {
      logoImage = await _downloadImage(customLogoUrl);
    } else if (!useCustomLogo) {
      final firmLogo = firmRecord?.firmLogo ?? Globals.firmDetails?.firmLogo;
      if (firmLogo != null && firmLogo.isNotEmpty) {
        logoImage = await _downloadImage(firmLogo);
      }
    }
  }

  pw.MemoryImage? signatureImage;
  if (enableSignature && showImageSignature) {
    if (signatureBytes != null) {
      signatureImage = pw.MemoryImage(signatureBytes);
    } else if (signatureUrl != null && signatureUrl.isNotEmpty) {
      signatureImage = await _downloadImage(signatureUrl);
    }
  }

  pw.MemoryImage? paymentQrImage;
  if (showPaymentQrSetting) {
    if (overridePaymentQrBytes != null) {
      paymentQrImage = pw.MemoryImage(overridePaymentQrBytes);
    } else if (paymentQrUrl != null && paymentQrUrl.isNotEmpty) {
      paymentQrImage = await _downloadImage(paymentQrUrl);
    }
  }
  // A QR with no image (not uploaded, or failed to download) prints nothing.
  final bool showPaymentQr = paymentQrImage != null;
  final double qrPx = scaledImageSize(84, paymentQrSize);
  final bool showPaymentBlock = showPaymentUpi || showPaymentQr;

  // 5. Parse line items & resolve service names
  List<Map<String, dynamic>> itemsList = [];
  if (invoice.items != null && invoice.items!.isNotEmpty) {
    try {
      final decoded = jsonDecode(invoice.items!);
      if (decoded is List) {
        itemsList = decoded
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }
    } catch (e) {
      debugPrint('Error decoding invoice items JSON: $e');
    }
  }

  final serviceIds = itemsList
      .map((e) => e['id'] as String?)
      .whereType<String>()
      .toList();
  final serviceMap = <String, String>{};
  if (serviceIds.isNotEmpty) {
    try {
      final services = await (db.select(
        db.services,
      )..where((t) => t.id.isIn(serviceIds))).get();
      for (final s in services) {
        if (s.serviceName != null) {
          serviceMap[s.id] = s.serviceName!;
        }
      }
    } catch (e) {
      debugPrint('Error fetching services: $e');
    }
  }

  // 6. Calculations
  // GST columns/amounts are only computed and shown when the firm has a GST
  // number configured (firms.gst_number set and not empty).
  final bool gstEnabled = gstNumber != null;
  double subtotal = 0.0;
  double discountTotal = 0.0;
  double gstTotal = 0.0;
  for (final item in itemsList) {
    final double qty = (item['qty'] ?? 1).toDouble();
    final double rate = (item['rate'] ?? 0.0).toDouble();
    final double total = (item['total'] ?? (qty * rate)).toDouble();
    subtotal += qty * rate;
    discountTotal += (qty * rate) - total;
    if (gstEnabled) {
      final Object? rawGstPct = item['gst'] ?? item['gst_percentage'] ?? 0;
      final int gstPct = rawGstPct is num ? rawGstPct.toInt() : 0;
      final Object? rawGstAmt = item['gst_amount'];
      final double gstAmt = rawGstAmt is num
          ? rawGstAmt.toDouble()
          : total * gstPct / 100.0;
      gstTotal += gstAmt;
    }
  }

  final double amountAfterDiscount = subtotal - discountTotal;
  final bool hasAnyDiscount = discountTotal > 0.01;
  // The Discount % column needs both: the layout toggle is on AND at least one
  // item actually carries a discount.
  final bool showDiscountColumn = showDiscountSetting && hasAnyDiscount;
  final int tdsPercent = invoice.tdsPercentage ?? 0;
  // TDS base matches the app: GST-inclusive taxable total when GST is enabled.
  final double tdsBase = gstEnabled
      ? amountAfterDiscount + gstTotal
      : amountAfterDiscount;
  final double tdsAmount = tdsBase * (tdsPercent / 100.0);
  final double finalGrandTotal = invoice.grandTotal ?? (tdsBase - tdsAmount);

  // Formatter helpers
  final indianFormat = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ');
  final indianFormatRaw = NumberFormat.currency(locale: 'en_IN', symbol: '');

  String formatCurrency(double val) {
    return indianFormat.format(val).trim();
  }

  String formatCurrencyRaw(double val) {
    return indianFormatRaw.format(val).trim();
  }

  PdfColor blendWithWhite(PdfColor color, double opacity) {
    return PdfColor(
      color.red * opacity + (1.0 - opacity),
      color.green * opacity + (1.0 - opacity),
      color.blue * opacity + (1.0 - opacity),
    );
  }

  final String formattedDate = invoice.invoiceDate != null
      ? DateFormat('dd MMM, yyyy').format(invoice.invoiceDate!)
      : DateFormat('dd MMM, yyyy').format(DateTime.now());

  // 7. Client address resolution.
  // If the client source is "Referred", use the referred firm's
  // details (refFirmName, refFirmAddress, firmContactNumber) for the
  // "Billed To" section instead of the client's own details.
  final bool isReferred =
      (client.clientSource?.trim().toLowerCase() ?? '') == 'referred';
  final String billedToName = isReferred
      ? (client.refFirmName?.trim().isNotEmpty == true
            ? client.refFirmName!.trim()
            : (client.name ?? 'Unnamed Client'))
      : (client.name ?? 'Unnamed Client');
  final String billedToAddress = isReferred
      ? (client.refFirmAddress?.trim().isNotEmpty == true
            ? client.refFirmAddress!.trim()
            : 'No address provided')
      : (() {
          final parts = [
            if (client.address != null && client.address!.trim().isNotEmpty)
              client.address!.trim(),
            if (client.state != null && client.state!.trim().isNotEmpty)
              client.state!.trim(),
            if (client.pincode != null && client.pincode!.trim().isNotEmpty)
              client.pincode!.trim(),
          ];
          return parts.isEmpty ? 'No address provided' : parts.join(', ');
        })();
  final String billedToContact = isReferred
      ? (client.firmContactNumber?.trim() ?? '')
      : (client.contactNumber1?.trim() ?? '');

  final String clientAddress = billedToAddress;

  // 8. Build PDF layout
  final pdf = pw.Document();

  // Mock logo builder
  pw.Widget buildMockLogo(PdfColor color, bool inverse) {
    return pw.Container(
      width: logoPx,
      height: logoPx,
      decoration: pw.BoxDecoration(
        color: inverse ? PdfColors.white : color,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8)),
      ),
      alignment: pw.Alignment.center,
      child: pw.Text(
        firmName.isNotEmpty ? firmName.substring(0, 1).toUpperCase() : 'A',
        style: pw.TextStyle(
          font: fontBold,
          fontSize: logoPx * 22 / 42,
          color: inverse ? color : PdfColors.white,
        ),
      ),
    );
  }

  pw.Widget logoWidget(PdfColor color, bool inverse) {
    if (logoImage != null) {
      return pw.ClipRRect(
        horizontalRadius: 8,
        verticalRadius: 8,
        child: pw.Container(
          width: logoPx,
          height: logoPx,
          // White backing so a transparent logo stays visible on the accent
          // header; the image fills (crops to) the whole frame.
          color: PdfColors.white,
          child: pw.Image(
            logoImage,
            width: logoPx,
            height: logoPx,
            fit: pw.BoxFit.cover,
          ),
        ),
      );
    }
    return buildMockLogo(color, inverse);
  }

  // ── Template Header Renderers ──────────────────────────────────────────────

  pw.Widget buildHeaderProfessional() {
    return pw.Container(
      padding: const pw.EdgeInsets.all(16),
      margin: const pw.EdgeInsets.only(bottom: 12),
      decoration: pw.BoxDecoration(
        color: accentColor,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Expanded(
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                if (showLogo) ...[
                  logoWidget(accentColor, true),
                  pw.SizedBox(width: 12),
                ],
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        firmName.toUpperCase(),
                        style: pw.TextStyle(
                          font: fontBold,
                          fontSize: 16,
                          color: PdfColors.white,
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        firmAddress,
                        style: pw.TextStyle(
                          font: fontNormal,
                          fontSize: 10,
                          color: PdfColors.white,
                        ),
                      ),
                      pw.Text(
                        'Email: $firmEmail',
                        style: pw.TextStyle(
                          font: fontNormal,
                          fontSize: 10,
                          color: PdfColors.white,
                        ),
                      ),
                      pw.Text(
                        'Phone: $firmPhone',
                        style: pw.TextStyle(
                          font: fontNormal,
                          fontSize: 10,
                          color: PdfColors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(width: 16),
          pw.Text(
            'INVOICE',
            style: pw.TextStyle(
              font: fontBold,
              fontSize: 22,
              color: PdfColors.white,
            ),
          ),
        ],
      ),
    );
  }

  pw.Widget buildHeaderBold() {
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 12),
      child: pw.Column(
        children: [
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(
              vertical: 14,
              horizontal: 16,
            ),
            decoration: pw.BoxDecoration(
              color: accentColor,
              borderRadius: const pw.BorderRadius.only(
                topLeft: pw.Radius.circular(4),
                topRight: pw.Radius.circular(4),
              ),
            ),
            child: pw.Text(
              'INVOICE',
              style: pw.TextStyle(
                font: fontBold,
                fontSize: 30,
                color: PdfColors.white,
              ),
            ),
          ),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(
              vertical: 10,
              horizontal: 16,
            ),
            decoration: pw.BoxDecoration(
              color: blendWithWhite(accentColor, 0.12),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Expanded(
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      if (showLogo) ...[
                        logoWidget(accentColor, false),
                        pw.SizedBox(width: 10),
                      ],
                      pw.Expanded(
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              firmName,
                              style: pw.TextStyle(
                                font: fontBold,
                                fontSize: 13,
                                color: PdfColors.black,
                              ),
                            ),
                            pw.Text(
                              firmAddress,
                              style: pw.TextStyle(
                                font: fontNormal,
                                fontSize: 9,
                                color: PdfColors.black,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 16),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      firmEmail,
                      style: pw.TextStyle(
                        font: fontNormal,
                        fontSize: 9,
                        color: PdfColors.black,
                      ),
                    ),
                    pw.Text(
                      firmPhone,
                      style: pw.TextStyle(
                        font: fontNormal,
                        fontSize: 9,
                        color: PdfColors.black,
                      ),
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

  pw.Widget buildHeaderElegant() {
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 4),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          if (showLogo) ...[
            pw.Center(child: logoWidget(accentColor, false)),
            pw.SizedBox(height: 10),
          ],
          pw.Text(
            firmName.toUpperCase(),
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              font: fontBold,
              fontSize: 14,
              color: accentColor,
              letterSpacing: 3.0,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            firmAddress,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              font: fontNormal,
              fontSize: 9,
              color: PdfColors.black,
            ),
          ),
          pw.Text(
            '$firmEmail  \u2022  $firmPhone',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              font: fontNormal,
              fontSize: 9,
              color: PdfColors.black,
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Expanded(
                child: pw.Divider(color: accentColor, thickness: 1.5),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 12),
                child: pw.Text(
                  'INVOICE',
                  style: pw.TextStyle(
                    font: fontBold,
                    fontSize: 13,
                    color: accentColor,
                    letterSpacing: 4.0,
                  ),
                ),
              ),
              pw.Expanded(
                child: pw.Divider(color: accentColor, thickness: 1.5),
              ),
            ],
          ),
          pw.SizedBox(height: 6),
        ],
      ),
    );
  }

  pw.Widget buildHeaderCorporate() {
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 12),
      child: pw.ClipRRect(
        horizontalRadius: 4,
        verticalRadius: 4,
        child: pw.Container(
          decoration: pw.BoxDecoration(
            border: pw.Border(
              left: pw.BorderSide(color: accentColor, width: 6),
              top: pw.BorderSide(color: blendWithWhite(accentColor, 0.2)),
              right: pw.BorderSide(color: blendWithWhite(accentColor, 0.2)),
              bottom: pw.BorderSide(color: blendWithWhite(accentColor, 0.2)),
            ),
          ),
          child: pw.Padding(
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      if (showLogo) ...[
                        logoWidget(accentColor, false),
                        pw.SizedBox(width: 10),
                      ],
                      pw.Expanded(
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              firmName,
                              style: pw.TextStyle(
                                font: fontBold,
                                fontSize: 14,
                                color: PdfColors.black,
                              ),
                            ),
                            pw.SizedBox(height: 3),
                            pw.Text(
                              firmAddress,
                              style: pw.TextStyle(
                                font: fontNormal,
                                fontSize: 9,
                                color: PdfColors.black,
                              ),
                            ),
                            pw.Text(
                              firmEmail,
                              style: pw.TextStyle(
                                font: fontNormal,
                                fontSize: 9,
                                color: PdfColors.black,
                              ),
                            ),
                            pw.Text(
                              firmPhone,
                              style: pw.TextStyle(
                                font: fontNormal,
                                fontSize: 9,
                                color: PdfColors.black,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 16),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'INVOICE',
                      style: pw.TextStyle(
                        font: fontBold,
                        fontSize: 20,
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

  pw.Widget buildHeaderClassicMinimalist() {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (showLogo) ...[
                    logoWidget(accentColor, false),
                    pw.SizedBox(width: 12),
                  ],
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          firmName,
                          style: pw.TextStyle(
                            font: fontBold,
                            fontSize: 16,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.SizedBox(height: 4),
                        pw.Text(
                          firmAddress,
                          style: pw.TextStyle(
                            font: fontNormal,
                            fontSize: 10,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          'Email: $firmEmail',
                          style: pw.TextStyle(
                            font: fontNormal,
                            fontSize: 10,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          'Phone: $firmPhone',
                          style: pw.TextStyle(
                            font: fontNormal,
                            fontSize: 10,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 16),
            pw.Text(
              'INVOICE',
              style: pw.TextStyle(
                font: fontBold,
                fontSize: 24,
                color: accentColor,
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 16),
        pw.Divider(color: blendWithWhite(accentColor, 0.3), thickness: 1.5),
        pw.SizedBox(height: 8),
      ],
    );
  }

  // ── Table Renderers (6 columns) ───────────────────────────────────────────

  final tableHeaderColor =
      selectedTemplate == 'Minimalist' || selectedTemplate == 'Elegant'
      ? null
      : selectedTemplate == 'Bold'
      ? accentColor
      : selectedTemplate == 'Corporate'
      ? blendWithWhite(accentColor, 0.15)
      : blendWithWhite(accentColor, 0.1);

  final tableHeaderTextColor = selectedTemplate == 'Bold'
      ? PdfColors.white
      : accentColor;

  pw.Widget buildTableHeader() {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      decoration: pw.BoxDecoration(
        color: tableHeaderColor,
        borderRadius: selectedTemplate == 'Bold'
            ? const pw.BorderRadius.all(pw.Radius.circular(3))
            : null,
      ),
      child: pw.Row(
        children: [
          pw.Expanded(
            flex: 3,
            child: pw.Text(
              'Sl. No.',
              style: pw.TextStyle(
                font: fontBold,
                fontSize: 11,
                color: tableHeaderTextColor,
              ),
            ),
          ),
          pw.Expanded(
            flex: 9,
            child: pw.Text(
              'Service Description',
              style: pw.TextStyle(
                font: fontBold,
                fontSize: 11,
                color: tableHeaderTextColor,
              ),
            ),
          ),
          if (showQtyColumn)
            pw.Expanded(
              flex: 3,
              child: pw.Text(
                'Qty',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: fontBold,
                  fontSize: 11,
                  color: tableHeaderTextColor,
                ),
              ),
            ),
          pw.Expanded(
            flex: 4,
            child: pw.Text(
              'Rate',
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                font: fontBold,
                fontSize: 11,
                color: tableHeaderTextColor,
              ),
            ),
          ),
          if (showDiscountColumn)
            pw.Expanded(
              flex: 4,
              child: pw.Text(
                'Discount %',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: fontBold,
                  fontSize: 11,
                  color: tableHeaderTextColor,
                ),
              ),
            ),
          if (gstEnabled)
            pw.Expanded(
              flex: 4,
              child: pw.Text(
                'GST %',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: fontBold,
                  fontSize: 11,
                  color: tableHeaderTextColor,
                ),
              ),
            ),
          pw.Expanded(
            flex: 5,
            child: pw.Text(
              'Amount',
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                font: fontBold,
                fontSize: 11,
                color: tableHeaderTextColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  pw.Widget buildBilledToRow() {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'BILLED TO:',
                style: pw.TextStyle(
                  font: fontBold,
                  fontSize: 10,
                  color: PdfColors.black,
                ),
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                billedToName,
                style: pw.TextStyle(
                  font: fontBold,
                  fontSize: 14,
                  color: PdfColors.black,
                ),
              ),
              pw.SizedBox(height: 4),
              pw.Container(
                constraints: const pw.BoxConstraints(maxWidth: 240),
                child: pw.Text(
                  clientAddress,
                  style: pw.TextStyle(
                    font: fontNormal,
                    fontSize: 11,
                    color: PdfColors.black,
                  ),
                ),
              ),
              if (!isReferred &&
                  client.email != null &&
                  client.email!.trim().isNotEmpty) ...[
                pw.SizedBox(height: 2),
                pw.Text(
                  'Email: ${client.email!.trim()}',
                  style: pw.TextStyle(
                    font: fontNormal,
                    fontSize: 10,
                    color: PdfColors.black,
                  ),
                ),
              ],
              if (billedToContact.isNotEmpty) ...[
                pw.SizedBox(height: 2),
                pw.Text(
                  'Phone: $billedToContact',
                  style: pw.TextStyle(
                    font: fontNormal,
                    fontSize: 10,
                    color: PdfColors.black,
                  ),
                ),
              ],
            ],
          ),
        ),
        pw.SizedBox(width: 16),
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            _metaRowPdf(
              'Invoice No:',
              invoice.invoiceNumber ?? '',
              fontNormal,
              fontBold,
            ),
            pw.SizedBox(height: 4),
            _metaRowPdf('Date of Issue:', formattedDate, fontNormal, fontBold),
            pw.SizedBox(height: 4),
            _metaRowPdf(
              'Invoice Type:',
              invoice.saleType ?? 'Credit',
              fontNormal,
              fontBold,
            ),
            if (gstNumber != null) ...[
              pw.SizedBox(height: 4),
              _metaRowPdf('GST No:', gstNumber, fontNormal, fontBold),
            ],
            if (panNumber != null) ...[
              pw.SizedBox(height: 4),
              _metaRowPdf('PAN No:', panNumber, fontNormal, fontBold),
            ],
          ],
        ),
      ],
    );
  }

  /// "Subject" box above the reference table; only built when the invoice has
  /// a subject. It has no fixed height: it grows with the lines of text.
  pw.Widget buildSubjectCard(String subject) {
    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey300, width: 0.8),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            'SUBJECT',
            style: pw.TextStyle(
              font: fontBold,
              fontSize: 9,
              color: accentColor,
              letterSpacing: 0.6,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            subject,
            style: pw.TextStyle(
              font: fontNormal,
              fontSize: 10,
              color: PdfColors.black,
            ),
          ),
        ],
      ),
    );
  }

  /// Reference details as a table below the subject: Sl. No. plus one column
  /// per field, one row per reference card. A row is as tall as its longest
  /// cell.
  pw.Widget buildReferenceTable(ReferenceTable table) {
    pw.Widget cell(
      String text, {
      required bool header,
      pw.TextAlign align = pw.TextAlign.left,
    }) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          font: header ? fontBold : fontNormal,
          fontSize: header ? 8.5 : 9.5,
          color: PdfColors.black,
        ),
      ),
    );

    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.8),
      defaultVerticalAlignment: pw.TableCellVerticalAlignment.top,
      columnWidths: {
        0: const pw.FixedColumnWidth(ReferenceTable.serialWidth),
        for (var i = 0; i < table.flex.length; i++)
          i + 1: pw.FlexColumnWidth(table.flex[i]),
      },
      children: [
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: PdfColors.grey100),
          children: [
            cell(ReferenceTable.serialHeader, header: true),
            for (final h in table.headers) cell(h, header: true),
          ],
        ),
        for (var r = 0; r < table.rows.length; r++)
          pw.TableRow(
            children: [
              cell('${r + 1}', header: false),
              for (final v in table.rows[r]) cell(v, header: false),
            ],
          ),
      ],
    );
  }

  /// Case details (one row, no serial number) below the subject.
  pw.Widget buildCaseTable(ReferenceTable table) {
    pw.Widget cell(String text, {required bool header}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          font: header ? fontBold : fontNormal,
          fontSize: header ? 8.5 : 9.5,
          color: PdfColors.black,
        ),
      ),
    );

    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.8),
      defaultVerticalAlignment: pw.TableCellVerticalAlignment.top,
      columnWidths: {
        for (var i = 0; i < table.flex.length; i++)
          i: pw.FlexColumnWidth(table.flex[i]),
      },
      children: [
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: PdfColors.grey100),
          children: [for (final h in table.headers) cell(h, header: true)],
        ),
        for (final row in table.rows)
          pw.TableRow(
            children: [for (final v in row) cell(v, header: false)],
          ),
      ],
    );
  }

  pw.Widget buildLineItemRow({
    required int index,
    required String name,
    required String qty,
    required String rate,
    required String discount,
    required String amount,
    String gstPct = '',
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: PdfColors.grey200, width: 0.5),
        ),
      ),
      child: pw.Row(
        children: [
          pw.Expanded(
            flex: 3,
            child: pw.Text(
              '$index',
              style: pw.TextStyle(
                font: fontNormal,
                fontSize: 11,
                color: PdfColors.black,
              ),
            ),
          ),
          pw.Expanded(
            flex: 9,
            child: pw.Text(
              name,
              style: pw.TextStyle(
                font: fontNormal,
                fontSize: 11,
                color: PdfColors.black,
              ),
            ),
          ),
          if (showQtyColumn)
            pw.Expanded(
              flex: 3,
              child: pw.Text(
                qty,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: fontNormal,
                  fontSize: 11,
                  color: PdfColors.black,
                ),
              ),
            ),
          pw.Expanded(
            flex: 4,
            child: pw.Text(
              rate,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                font: fontNormal,
                fontSize: 11,
                color: PdfColors.black,
              ),
            ),
          ),
          if (showDiscountColumn)
            pw.Expanded(
              flex: 4,
              child: pw.Text(
                discount,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: fontNormal,
                  fontSize: 11,
                  color: PdfColors.black,
                ),
              ),
            ),
          if (gstEnabled)
            pw.Expanded(
              flex: 4,
              child: pw.Text(
                gstPct,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: fontNormal,
                  fontSize: 11,
                  color: PdfColors.black,
                ),
              ),
            ),
          pw.Expanded(
            flex: 5,
            child: pw.Text(
              '₹ $amount',
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                font: fontBold,
                fontSize: 11,
                color: PdfColors.black,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Helper rows for totals & bank details ──────────────────────────────────

  pw.Widget buildTotalRow(
    String label,
    String value,
    bool isBold, {
    PdfColor? color,
  }) {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(
            font: isBold ? fontBold : fontNormal,
            fontSize: isBold ? 13 : 11,
            color: (isBold ? color : null) ?? PdfColors.black,
          ),
        ),
        pw.Text(
          value,
          style: pw.TextStyle(
            font: isBold ? fontBold : fontNormal,
            fontSize: isBold ? 14 : 11,
            color: (isBold ? color : null) ?? PdfColors.black,
          ),
        ),
      ],
    );
  }

  pw.Widget buildBankRow(String label, String value) {
    if (value.trim().isEmpty) return pw.SizedBox();
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 60,
            child: pw.Text(
              label,
              style: pw.TextStyle(
                font: fontNormal,
                fontSize: 9,
                color: PdfColors.black,
              ),
            ),
          ),
          pw.Expanded(
            child: pw.Text(
              value,
              style: pw.TextStyle(
                font: fontBold,
                fontSize: 9,
                color: PdfColors.black,
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool showHeaderDivider =
      selectedTemplate == 'Minimalist' ||
      selectedTemplate == 'Elegant' ||
      selectedTemplate == 'Corporate';

  // ── Summary block: terms, totals, bank details and signature ──────────────
  // Rendered as the last widget of the page *body* rather than in the page
  // footer, so MultiPage measures it for real: if it does not fit under the
  // last line item it moves to a new page on its own, and no page-count
  // estimation is needed. Inseparable keeps the block in one piece (a bare
  // Column could be split across two pages).
  pw.Widget buildSummaryBlock() {
    final bool hasSignatureImage = showImageSignature && signatureImage != null;
    final double paymentWidth = showPaymentBlock
        ? (showPaymentQr ? paymentBoxWidth(paymentQrSize) : 130)
        : 0;
    final double signatureWidth = enableSignature
        ? signatureBoxWidth(hasImage: hasSignatureImage, percent: signatureSize)
        : 0;
    // A big QR + signature must not squash the bank card: it then gets its own
    // full-width row above the signature.
    final bool bankOnOwnRow = bankDetailsOnOwnRow(
      showBankDetails: showBankDetails,
      paymentWidth: paymentWidth,
      signatureWidth: signatureWidth,
    );

    // "Scan to pay" content: QR and/or UPI ID. Sits inside the bank card,
    // right of a vertical divider; in a box of its own when bank details are
    // hidden. Either way it is [paymentWidth] wide including 24pt of
    // padding / divider gap, so it grows with the QR and never overflows.
    final pw.Widget? paymentContent = showPaymentBlock
        ? pw.SizedBox(
            width: paymentWidth - 24,
            child: pw.Column(
              mainAxisSize: pw.MainAxisSize.min,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  showPaymentQr ? 'SCAN TO PAY' : 'PAY VIA UPI',
                  style: pw.TextStyle(
                    font: fontBold,
                    fontSize: 10,
                    color: accentColor,
                  ),
                ),
                if (showPaymentQr) ...[
                  pw.SizedBox(height: 8),
                  pw.Container(
                    width: qrPx,
                    height: qrPx,
                    color: PdfColors.white,
                    alignment: pw.Alignment.center,
                    child: pw.Image(paymentQrImage!, fit: pw.BoxFit.contain),
                  ),
                ],
                if (showPaymentUpi) ...[
                  pw.SizedBox(height: 8),
                  pw.Text(
                    'UPI ID',
                    style: pw.TextStyle(
                      font: fontNormal,
                      fontSize: 9,
                      color: PdfColors.black,
                    ),
                  ),
                  pw.Text(
                    upiId.trim(),
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      font: fontBold,
                      fontSize: 10,
                      color: PdfColors.black,
                    ),
                  ),
                ],
              ],
            ),
          )
        : null;

    pw.BoxDecoration cardDecoration() => pw.BoxDecoration(
      color: PdfColors.grey50,
      borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
      border: pw.Border.all(color: PdfColors.grey200),
    );

    final pw.Widget bankColumn = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'BANK DETAILS',
          style: pw.TextStyle(font: fontBold, fontSize: 10, color: accentColor),
        ),
        pw.SizedBox(height: 8),
        buildBankRow('Bank:', bankName),
        buildBankRow('A/C Name:', accountName),
        buildBankRow('A/C No:', accountNumber),
        buildBankRow('IFSC:', ifscCode),
      ],
    );

    final pw.Widget? bankBox = showBankDetails
        ? pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: cardDecoration(),
            child: paymentContent == null
                ? bankColumn
                // Bank details | divider | QR / UPI. The divider is drawn
                // over the gap and spans whichever side is taller (a Row
                // cannot stretch to its own height in the pdf package).
                : pw.Stack(
                    children: [
                      pw.Row(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Expanded(child: bankColumn),
                          pw.SizedBox(width: 24.8),
                          paymentContent,
                        ],
                      ),
                      pw.Positioned.fill(
                        child: pw.Row(
                          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                          children: [
                            pw.Expanded(child: pw.SizedBox()),
                            pw.SizedBox(width: 12),
                            pw.Container(width: 0.8, color: PdfColors.grey400),
                            pw.SizedBox(width: 12 + paymentWidth - 24),
                          ],
                        ),
                      ),
                    ],
                  ),
          )
        : null;
    // Only when bank details are hidden: the QR / UPI in a box of its own.
    final pw.Widget? paymentBox = (!showBankDetails && paymentContent != null)
        ? pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: cardDecoration(),
            child: paymentContent,
          )
        : null;
    final pw.Widget? signatureBox = enableSignature
        ? pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              if (digitalSigner != null)
                _digitalSignatureField(
                  signer: digitalSigner,
                  image: showImageSignature ? signatureImage : null,
                  imageSizePercent: signatureSize,
                  fontNormal: fontNormal,
                  fontBold: fontBold,
                )
              else if (showImageSignature && signatureImage != null)
                pw.Container(
                  height: scaledImageSize(45, signatureSize),
                  width: scaledImageSize(140, signatureSize),
                  alignment: pw.Alignment.center,
                  child: pw.Image(signatureImage, fit: pw.BoxFit.contain),
                )
              else
                pw.SizedBox(height: 45),
              pw.Container(
                width: showImageSignature && signatureImage != null
                    ? scaledImageSize(140, signatureSize)
                    : 140,
                height: 1.2,
                color: PdfColors.grey400,
                margin: const pw.EdgeInsets.symmetric(vertical: 6),
              ),
              pw.Text(
                signatoryTitle,
                style: pw.TextStyle(
                  font: fontBold,
                  fontSize: 10,
                  color: PdfColors.black,
                ),
              ),
              pw.Text(
                firmName,
                style: pw.TextStyle(
                  font: fontNormal,
                  fontSize: 9,
                  color: PdfColors.black,
                ),
              ),
            ],
          )
        : null;

    final pw.Widget? bottomRow =
        (bankBox == null && paymentBox == null && signatureBox == null)
        ? null
        : bankOnOwnRow
        ? pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              bankBox!,
              pw.SizedBox(height: 12),
              pw.Row(
                mainAxisAlignment: paymentBox != null && signatureBox != null
                    ? pw.MainAxisAlignment.spaceBetween
                    : paymentBox != null
                    ? pw.MainAxisAlignment.start
                    : pw.MainAxisAlignment.end,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [?paymentBox, ?signatureBox],
              ),
            ],
          )
        : pw.Row(
            mainAxisAlignment: bankBox != null || paymentBox != null
                ? pw.MainAxisAlignment.start
                : pw.MainAxisAlignment.end,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              if (bankBox != null) pw.Expanded(child: bankBox),
              if (paymentBox != null) ...[
                if (bankBox != null) pw.SizedBox(width: 12),
                paymentBox,
                if (bankBox == null && signatureBox != null) pw.Spacer(),
              ],
              if (signatureBox != null) ...[
                if (bankBox != null || paymentBox != null)
                  pw.SizedBox(width: 24),
                signatureBox,
              ],
            ],
          );

    return pw.Inseparable(
      child: pw.Column(
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          pw.Divider(color: PdfColors.grey300, thickness: 1),
          pw.SizedBox(height: 12),
          // Totals and Terms
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                mainAxisAlignment: showTerms
                    ? pw.MainAxisAlignment.spaceBetween
                    : pw.MainAxisAlignment.end,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (showTerms)
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'Terms & Conditions:',
                            style: pw.TextStyle(
                              font: fontBold,
                              fontSize: 10,
                              color: PdfColors.black,
                            ),
                          ),
                          pw.SizedBox(height: 4),
                          pw.Text(
                            termsText,
                            style: pw.TextStyle(
                              font: fontNormal,
                              fontSize: 9,
                              color: PdfColors.black,
                              lineSpacing: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (showTerms) pw.SizedBox(width: 24),
                  pw.Container(
                    width: 200,
                    child: pw.Column(
                      children: [
                        buildTotalRow(
                          'Subtotal',
                          formatCurrency(subtotal),
                          false,
                        ),
                        pw.SizedBox(height: 6),
                        if (hasAnyDiscount) ...[
                          buildTotalRow(
                            'Discount',
                            '- ${formatCurrency(discountTotal)}',
                            false,
                          ),
                          pw.SizedBox(height: 6),
                        ],
                        if (gstEnabled) ...[
                          buildTotalRow('GST', formatCurrency(gstTotal), false),
                          pw.SizedBox(height: 6),
                        ],
                        if (tdsPercent > 0) ...[
                          buildTotalRow(
                            'TDS ($tdsPercent%)',
                            '- ${formatCurrency(tdsAmount)}',
                            false,
                          ),
                          pw.SizedBox(height: 6),
                        ],
                        pw.Divider(color: PdfColors.grey300),
                        pw.SizedBox(height: 6),
                        buildTotalRow(
                          'Grand Total',
                          formatCurrency(finalGrandTotal),
                          true,
                          color: accentColor,
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              pw.SizedBox(height: 12),

              // Bank details, payment QR and signature
              ?bottomRow,
            ],
          ),
        ],
      ),
    );
  }

  // 9. Put page layouts together
  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      theme: pw.ThemeData.withFont(
        base: fontNormal,
        bold: fontBold,
        italic: fontItalic,
        boldItalic: fontBoldItalic,
        fontFallback: [notoSans, notoSansBold],
      ),
      header: (pw.Context context) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            // 1. Firm Header
            if (selectedTemplate == 'Professional')
              buildHeaderProfessional()
            else if (selectedTemplate == 'Bold')
              buildHeaderBold()
            else if (selectedTemplate == 'Elegant')
              buildHeaderElegant()
            else if (selectedTemplate == 'Corporate')
              buildHeaderCorporate()
            else
              buildHeaderClassicMinimalist(),

            pw.SizedBox(height: 8),

            // 2. Billed To & Invoice Details Row
            buildBilledToRow(),

            // 3. Subject, then the reference details table below it. Each
            // shows only when it has content.
            if (referenceTable != null ||
                subjectText != null ||
                caseTable != null) ...[
              pw.SizedBox(height: 14),
              if (subjectText != null) buildSubjectCard(subjectText),
              if (caseTable != null) ...[
                if (subjectText != null) pw.SizedBox(height: 8),
                buildCaseTable(caseTable),
              ],
              if (referenceTable != null) ...[
                if (subjectText != null || caseTable != null)
                  pw.SizedBox(height: 8),
                buildReferenceTable(referenceTable),
              ],
              pw.SizedBox(height: 14),
            ] else
              pw.SizedBox(height: 24),

            // 4. Table Header
            buildTableHeader(),
            if (showHeaderDivider)
              pw.Divider(color: PdfColors.grey300, height: 1),
            pw.SizedBox(height: 8),
          ],
        );
      },
      footer: (pw.Context context) {
        // Every page reserves the same height here, so layout never depends on
        // which page turns out to be the last one. Only the content differs, and
        // that is decided at paint time, when context.pagesCount is final.
        final bool isLastPage = context.pageNumber >= context.pagesCount;
        return pw.Column(
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            pw.SizedBox(
              width: double.infinity,
              height: 16,
              child: isLastPage
                  ? null
                  : pw.Column(
                      children: [
                        pw.Divider(
                          color: PdfColors.grey200,
                          thickness: 0.5,
                          height: 1,
                        ),
                        pw.SizedBox(height: 3),
                        pw.Align(
                          alignment: pw.Alignment.centerRight,
                          child: pw.Text(
                            '...Continue to page ${context.pageNumber + 1}',
                            style: pw.TextStyle(
                              font: fontNormal,
                              fontSize: 9,
                              color: accentColor,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            if (showAdvokAdd) ...[
              pw.Divider(color: PdfColors.grey200, thickness: 0.8),
              pw.SizedBox(height: 0),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.center,
                children: [
                  pw.Text(
                    'Powered by ',
                    style: pw.TextStyle(
                      font: fontNormal,
                      fontSize: 8,
                      color: PdfColors.black,
                    ),
                  ),
                  pw.Text(
                    'Avdok',
                    style: pw.TextStyle(
                      font: fontBold,
                      fontSize: 8,
                      color: PdfColors.black,
                    ),
                  ),
                  pw.Text(
                    ' — Smart Legal Practice Management',
                    style: pw.TextStyle(
                      font: fontNormal,
                      fontSize: 8,
                      color: PdfColors.black,
                    ),
                  ),
                ],
              ),
            ],
          ],
        );
      },
      build: (pw.Context context) {
        return [
          // ── Line Items ──
          ...List.generate(itemsList.length, (index) {
            final item = itemsList[index];
            final double qty = (item['qty'] ?? 1).toDouble();
            final double rate = (item['rate'] ?? 0.0).toDouble();
            final double total = (item['total'] ?? (qty * rate)).toDouble();
            final name =
                serviceMap[item['id']] ?? item['name'] ?? 'Unnamed Service';

            double discountPct = 0.0;
            if (qty > 0 && rate > 0) {
              discountPct = (1 - total / (qty * rate)) * 100;
            }
            final String discountStr = discountPct > 0.01
                ? _formatDiscountValue(discountPct)
                : '0';

            // GST percentage is read from the invoice item JSON only — never
            // looked up from the services table.
            final Object? rawGstPct =
                item['gst'] ?? item['gst_percentage'] ?? 0;
            final int gstPct = rawGstPct is num ? rawGstPct.toInt() : 0;

            return buildLineItemRow(
              index: index + 1,
              name: name,
              qty: qty.toStringAsFixed(0),
              rate: formatCurrencyRaw(rate),
              discount: discountStr,
              amount: formatCurrencyRaw(total),
              gstPct: '$gstPct',
            );
          }),
          // Expanded + bottom Align pins the block to the bottom of whichever
          // page it lands on (the last page of items, or a page of its own).
          pw.Expanded(
            child: pw.Align(
              alignment: pw.Alignment.bottomLeft,
              child: buildSummaryBlock(),
            ),
          ),
        ];
      },
    ),
  );

  return pdf.save();
}

pw.Widget _metaRowPdf(
  String label,
  String value,
  pw.Font fontNormal,
  pw.Font fontBold,
) {
  return pw.Row(
    mainAxisSize: pw.MainAxisSize.min,
    children: [
      pw.Text(
        '$label ',
        style: pw.TextStyle(
          font: fontNormal,
          fontSize: 11,
          color: PdfColors.black,
        ),
      ),
      pw.Text(
        value,
        style: pw.TextStyle(
          font: fontBold,
          fontSize: 11,
          color: PdfColors.black,
        ),
      ),
    ],
  );
}

/// Formats a discount percentage for the line-item table, dropping
/// unnecessary trailing zeros: 5.2 → "5.2", 5.5 → "5.5", 3.0 → "3", 4.0 → "4".
String _formatDiscountValue(double value) {
  if (value <= 0.01) return '0';
  // Round to 2 decimals to avoid float noise, then trim trailing zeros.
  final rounded = double.parse(value.toStringAsFixed(2));
  if (rounded == rounded.toInt()) {
    return rounded.toInt().toString();
  }
  return rounded.toString();
}

/// The signature field of a DSC-signed invoice: the signature image (if
/// any) plus "Digitally signed by ... / Date: ...". This is the visible
/// appearance of the PDF signature; readers show the validity on click.
pw.Widget _digitalSignatureField({
  required DscPdfSigner signer,
  required pw.MemoryImage? image,
  required int imageSizePercent,
  required pw.Font fontNormal,
  required pw.Font fontBold,
}) {
  final double width = image != null
      ? scaledImageSize(140, imageSizePercent)
      : 140;
  final t = signer.signingTime;
  final offset = t.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final hh = offset.inHours.abs().toString().padLeft(2, '0');
  final mm = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
  final date = '${DateFormat('yyyy.MM.dd HH:mm:ss').format(t)} $sign$hh:$mm';

  return pw.Signature(
    name: 'Signature1',
    value: signer,
    date: t,
    flags: {PdfAnnotFlags.print},
    child: pw.Container(
      width: width,
      // Same height as the unsigned signature space, so the layout holds.
      constraints: const pw.BoxConstraints(minHeight: 45),
      alignment: pw.Alignment.bottomLeft,
      child: pw.Column(
        mainAxisSize: pw.MainAxisSize.min,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          if (image != null)
            pw.Container(
              height: scaledImageSize(36, imageSizePercent),
              width: width,
              alignment: pw.Alignment.center,
              child: pw.Image(image, fit: pw.BoxFit.contain),
            ),
          pw.Text(
            'Digitally signed by ${signer.signerName}',
            maxLines: 2,
            style: pw.TextStyle(
              font: fontBold,
              fontSize: 7,
              color: PdfColors.green900,
            ),
          ),
          pw.SizedBox(height: 1),
          pw.Text(
            'Date: $date',
            style: pw.TextStyle(
              font: fontNormal,
              fontSize: 6.5,
              color: PdfColors.grey800,
            ),
          ),
        ],
      ),
    ),
  );
}

// ── Helper to download network image as bytes ────────────────────────────────

Future<pw.MemoryImage?> _downloadImage(String url) async {
  try {
    // Through the image cache: decrypted, and available offline.
    final bytes = await StorageImageCache.load(
      resolveStorageUrl(url),
    ).timeout(const Duration(seconds: 5));
    if (bytes != null && bytes.isNotEmpty) return pw.MemoryImage(bytes);
  } catch (e) {
    debugPrint('Failed to download image from $url: $e');
  }
  return null;
}

// ── Convenience Wrappers ─────────────────────────────────────────────────────

/// Opens the native platform print dialog for the invoice.
Future<void> printInvoicePdf({
  required Invoice invoice,
  required Client client,
}) async {
  final bytes = await generateInvoicePdf(invoice: invoice, client: client);
  await Printing.layoutPdf(
    onLayout: (PdfPageFormat format) async => bytes,
    name: 'invoice_${invoice.invoiceNumber ?? "draft"}.pdf',
  );
}

/// Shares the invoice PDF via the platform's native share sheet.
Future<void> shareInvoicePdf({
  required Invoice invoice,
  required Client client,
}) async {
  final bytes = await generateInvoicePdf(invoice: invoice, client: client);
  await Printing.sharePdf(
    bytes: bytes,
    filename: 'invoice_${invoice.invoiceNumber ?? "draft"}.pdf',
  );
}

/// Saves the invoice PDF to the device's documents directory and returns the absolute path.
Future<String?> saveInvoicePdf({
  required Invoice invoice,
  required Client client,
}) async {
  try {
    final bytes = await generateInvoicePdf(invoice: invoice, client: client);
    final dir = await getApplicationDocumentsDirectory();
    final fileName =
        'invoice_${invoice.invoiceNumber ?? DateTime.now().millisecondsSinceEpoch}.pdf';
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes);
    return file.path;
  } catch (e) {
    debugPrint('Error saving PDF file: $e');
    return null;
  }
}
