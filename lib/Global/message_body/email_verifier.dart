String emailVerifierTemplate({required String otp}) {
  final int year = DateTime.now().year;
  return '''<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8" />
  <title>Your Avdok verification code</title>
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
              Your firm administrator has requested to verify your email address. Your one-time verification code is:
            </td>
          </tr>

          <!-- OTP -->
          <tr>
            <td style="font-size:22px; font-weight:bold; letter-spacing:4px; padding-bottom:16px;">
              $otp
            </td>
          </tr>

          <!-- Info -->
          <tr>
            <td style="font-size:13px; line-height:1.6; color:#333333; padding-bottom:16px;">
              This code will expire shortly and can be used only once.
              If you did not request this code, you can safely ignore this email.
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
