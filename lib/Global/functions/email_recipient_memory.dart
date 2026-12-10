import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/globals.dart';

/// Remembers the last address an email was sent to, per firm and per
/// recipient scope, so the send-email dialog can autofill it next time.
///
/// Scopes in use:
///  * `client:<clientId>`     — invoices, the client's ledger, single-client
///                              sale analysis
///  * `employee:<userId>`     — leave / attendance reports
///  * `reports`               — firm-level reports (P&L, cash flow, GST …)
///
/// Stored in Supabase (`public.email_recipients`, one row per firm + scope)
/// so it follows the firm across devices. It is read and written directly,
/// not through the Drift sync: sending an email needs a connection anyway.
/// A copy is kept in SharedPreferences as an offline / slow-network fallback.
class EmailRecipientMemory {
  EmailRecipientMemory._();

  static const String _table = 'email_recipients';
  static const Duration _timeout = Duration(seconds: 6);

  static String clientScope(String clientId) => 'client:$clientId';
  static String employeeScope(String userId) => 'employee:$userId';
  static const String reportsScope = 'reports';

  static String? get _firmId => Globals.firmDetails?.id;

  static String _cacheKey(String firmId, String scope) =>
      'last_email_to:$firmId:$scope';

  /// The address remembered for [scope], or null.
  static Future<String?> recall(String scope) async {
    final firmId = _firmId;
    if (firmId == null) return null;

    try {
      final row = await Supabase.instance.client
          .from(_table)
          .select('email')
          .eq('firm_id', firmId)
          .eq('scope', scope)
          .maybeSingle()
          .timeout(_timeout);
      final email = _clean(row?['email'] as String?);
      await _writeCache(firmId, scope, email);
      return email;
    } catch (e) {
      debugPrint('EmailRecipientMemory.recall($scope) fell back to cache: $e');
      return _readCache(firmId, scope);
    }
  }

  /// Remembers [email] for [scope]. When it equals [defaultEmail] (the
  /// address on the record) nothing needs remembering, so the entry is
  /// cleared and later edits to the record show through.
  static Future<void> remember(
    String scope,
    String email, {
    String? defaultEmail,
  }) async {
    final firmId = _firmId;
    if (firmId == null) return;

    final value = _clean(email);
    final fallback = _clean(defaultEmail);
    final clear =
        value == null ||
        (fallback != null && value.toLowerCase() == fallback.toLowerCase());

    await _writeCache(firmId, scope, clear ? null : value);

    try {
      final table = Supabase.instance.client.from(_table);
      if (clear) {
        await table
            .delete()
            .eq('firm_id', firmId)
            .eq('scope', scope)
            .timeout(_timeout);
      } else {
        await table
            .upsert({
              'firm_id': firmId,
              'scope': scope,
              'email': value,
            }, onConflict: 'firm_id,scope')
            .timeout(_timeout);
      }
    } catch (e) {
      // Remembering is a convenience; never fail the send because of it.
      debugPrint('EmailRecipientMemory.remember($scope) failed: $e');
    }
  }

  static String? _clean(String? email) {
    final v = email?.trim() ?? '';
    return v.isEmpty ? null : v;
  }

  static Future<String?> _readCache(String firmId, String scope) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return _clean(prefs.getString(_cacheKey(firmId, scope)));
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeCache(
    String firmId,
    String scope,
    String? email,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (email == null) {
        await prefs.remove(_cacheKey(firmId, scope));
      } else {
        await prefs.setString(_cacheKey(firmId, scope), email);
      }
    } catch (_) {}
  }
}
