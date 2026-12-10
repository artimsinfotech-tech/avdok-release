enum PinOtpAction { setup, update, remove }

/// Builds the PIN verification email sent for setup, update, or removal.
String pinOtpTemplate({required String otp, required PinOtpAction action}) {
  final year = DateTime.now().year;
  final actionDetails = switch (action) {
    PinOtpAction.setup => (
      title: 'Set up your Avdok PIN',
      heading: 'Confirm PIN setup',
      message:
          'Use the verification code below to finish setting up your Avdok security PIN.',
    ),
    PinOtpAction.update => (
      title: 'Update your Avdok PIN',
      heading: 'Confirm PIN update',
      message:
          'Use the verification code below to update your Avdok security PIN.',
    ),
    PinOtpAction.remove => (
      title: 'Remove your Avdok PIN',
      heading: 'Confirm PIN removal',
      message:
          'Use the verification code below to remove your Avdok security PIN.',
    ),
  };

  return '''<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>${actionDetails.title}</title>
</head>
<body style="margin:0; padding:0; background:#f5f5f5; font-family:Arial, Helvetica, sans-serif; color:#161616;">
  <table width="100%" cellpadding="0" cellspacing="0" role="presentation" style="padding:32px 16px;">
    <tr>
      <td align="center">
        <table width="480" cellpadding="0" cellspacing="0" role="presentation" style="max-width:480px; width:100%; background:#ffffff; border:1px solid #e5e5e5; border-radius:16px; overflow:hidden;">
          <tr>
            <td style="padding:28px 32px 20px; font-size:22px; font-weight:700; letter-spacing:-0.3px;">Avdok</td>
          </tr>
          <tr>
            <td style="padding:0 32px; font-size:20px; font-weight:700; line-height:1.35;">${actionDetails.heading}</td>
          </tr>
          <tr>
            <td style="padding:12px 32px 24px; font-size:14px; line-height:1.6; color:#4a4a4a;">${actionDetails.message}</td>
          </tr>
          <tr>
            <td style="padding:0 32px 24px;">
              <div style="background:#f4f4f4; border:1px solid #dedede; border-radius:12px; padding:16px; text-align:center; font-size:26px; font-weight:700; letter-spacing:7px; color:#111111;">$otp</div>
            </td>
          </tr>
          <tr>
            <td style="padding:0 32px 28px; font-size:13px; line-height:1.6; color:#666666;">This code expires shortly and can be used only once. If you did not request this action, you can safely ignore this email.</td>
          </tr>
          <tr>
            <td style="padding:16px 32px; border-top:1px solid #e5e5e5; font-size:12px; color:#888888;">© $year Avdok</td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
  <div style="display:none; font-size:1px; color:#f5f5f5; line-height:1px; max-height:0; max-width:0; opacity:0; overflow:hidden;">${DateTime.now().millisecondsSinceEpoch}</div>
</body>
</html>''';
}

String pinSetupOtpTemplate({required String otp}) =>
    pinOtpTemplate(otp: otp, action: PinOtpAction.setup);

String pinUpdateOtpTemplate({required String otp}) =>
    pinOtpTemplate(otp: otp, action: PinOtpAction.update);

String pinRemoveOtpTemplate({required String otp}) =>
    pinOtpTemplate(otp: otp, action: PinOtpAction.remove);
