import 'package:material_ui/material_ui.dart';

/// Transaction type value that enables the UPI-app dropdown.
const String kUpiTransactionType = 'UPI';

/// Popular UPI apps in India, offered when the transaction type is UPI.
const List<String> kUpiApps = [
  'BHIM',
  'Google Pay',
  'PhonePe',
  'Paytm',
  'Amazon Pay',
  'WhatsApp Pay',
  'CRED',
  'Navi',
  'MobiKwik',
  'Freecharge',
  'Bank App',
  'Other',
];

/// The UPI app to store for a transaction type: only UPI keeps one.
String? upiAppFor(String? transactionType, String? upiApp) {
  if (transactionType != kUpiTransactionType) return null;
  final trimmed = upiApp?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

/// Small rounded tag used in expense lists for transaction type / UPI app.
class ExpenseTag extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;

  const ExpenseTag({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: textTheme.bodySmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// The transaction-type tag plus (for UPI) the app tag, as list-card tags.
List<Widget> paymentTags(
  BuildContext context, {
  required String? transactionType,
  required String? upiApp,
}) {
  final colorScheme = Theme.of(context).colorScheme;
  final type = transactionType?.trim();
  final app = upiAppFor(type, upiApp);
  return [
    if (type != null && type.isNotEmpty)
      ExpenseTag(
        label: type,
        color: colorScheme.secondary,
        icon: Icons.account_balance_wallet_outlined,
      ),
    if (app != null)
      ExpenseTag(
        label: app,
        color: Colors.teal,
        icon: Icons.phone_android_rounded,
      ),
  ];
}
