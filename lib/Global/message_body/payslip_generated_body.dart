String payslipGeneratedTemplate({
  required String employeeName,
  required String monthYear,
  required String netPay,
  required String firmName,
  String? employeeId,
}) {
  final int year = DateTime.now().year;
  return '''<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8" />
  <title>Payslip Issued - Avdok</title>
</head>

<body style="margin:0; padding:0; background:#ffffff; font-family: Arial, Helvetica, sans-serif; color:#000000;">

  <table width="100%" cellpadding="0" cellspacing="0">
    <tr>
      <td align="center">
        <table width="480" cellpadding="0" cellspacing="0" style="padding:24px;">

          <!-- Brand -->
          <tr>
            <td style="font-size:18px; font-weight:bold; padding-bottom:16px;">
              Avdok
            </td>
          </tr>

          <!-- Message -->
          <tr>
            <td style="font-size:14px; line-height:1.6; padding-bottom:16px;">
              Dear <strong>$employeeName</strong>,<br><br>
              <strong>$firmName</strong> has generated your payslip for <strong>$monthYear</strong> with a net take-home salary of <strong>Rs. $netPay</strong>.<br><br>
              Please find your payslip PDF attached below.
              ${employeeId != null && employeeId.trim().isNotEmpty ? '<br><br>Employee ID: <strong>${employeeId.trim()}</strong>' : ''}
            </td>
          </tr>

          <!-- Info -->
          <tr>
            <td style="font-size:13px; line-height:1.6; color:#333333; padding-bottom:16px;">
              If you have any questions or require clarification regarding your salary structure, allowances, or deductions, please contact the administration or accounts department.
            </td>
          </tr>

          <!-- Footer -->
          <tr>
            <td style="font-size:12px; color:#777777; border-top:1px solid #e0e0e0; padding-top:12px;">
              © $year Avdok
            </td>
          </tr>

        </table>
      </td>
    </tr>
  </table>

  <!-- Unique identifier to prevent Gmail from clipping content -->
  <div style="display:none; font-size:1px; color:#ffffff; line-height:1px; max-height:0px; max-width:0px; opacity:0; overflow:hidden;">
    ${DateTime.now().millisecondsSinceEpoch}
  </div>

</body>
</html>
''';
}
