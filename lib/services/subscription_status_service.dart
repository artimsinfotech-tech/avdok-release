import 'package:supabase_flutter/supabase_flutter.dart';

/// Service to check subscription status based on paid_upto_date
class SubscriptionStatusService {
  static final SupabaseClient _client = Supabase.instance.client;

  /// Get subscription status display info
  static Future<SubscriptionStatusInfo> getStatusInfo(String firmId) async {
    try {
      final response = await _client
          .from('firms')
          .select('paid_upto_date')
          .eq('id', firmId)
          .maybeSingle();

      if (response == null) {
        return SubscriptionStatusInfo(
          status: 'unknown',
          statusDisplay: 'Unknown',
        );
      }

      final paidUptoStr = response['paid_upto_date'] as String?;
      if (paidUptoStr == null) {
        return SubscriptionStatusInfo(
          status: 'inactive',
          statusDisplay: 'Inactive',
        );
      }

      final paidUpto = DateTime.parse(paidUptoStr);
      final isActive = paidUpto.isAfter(DateTime.now());
      return SubscriptionStatusInfo(
        status: isActive ? 'active' : 'expired',
        statusDisplay: isActive
            ? 'Active (Paid upto ${_formatDate(paidUptoStr)})'
            : 'Expired (${_formatDate(paidUptoStr)})',
        paidUptoDate: paidUpto,
      );
    } catch (e) {
      return SubscriptionStatusInfo(
        status: 'error',
        statusDisplay: 'Error loading status',
      );
    }
  }

  static String _formatDate(String? dateStr) {
    if (dateStr == null) return 'N/A';
    try {
      final date = DateTime.parse(dateStr);
      return '${date.day}/${date.month}/${date.year}';
    } catch (e) {
      return 'N/A';
    }
  }
}

class SubscriptionStatusInfo {
  final String status;
  final String statusDisplay;
  final DateTime? paidUptoDate;

  SubscriptionStatusInfo({
    required this.status,
    required this.statusDisplay,
    this.paidUptoDate,
  });
}
