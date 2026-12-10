import 'package:avdok/database/database.dart';
import 'package:avdok/database/sync_to_drift_and_subscribe.dart';
import 'package:drift/drift.dart';

/// Resolves UUID foreign keys to human-readable display names.
///
/// This function follows naming conventions:
/// - Fields ending with `_id` are treated as foreign key references
/// - The referenced table and display column are determined by the field name
///
/// Examples:
/// - `district_id` → looks up in `district` table, returns `district_name`
/// - `court_complex_id` → looks up in `court_complex` table, returns `court_complex_name`
/// - `firm_id` → looks up in `firms` table, returns `firm_name`
///
/// If the UUID cannot be resolved, returns the original UUID string.
class UuidResolver {
  static final AppDatabase _db = AppDatabase.instance;

  /// Cache to avoid repeated database queries for the same UUID
  static final Map<String, String> _cache = {};

  /// Resolves a UUID value to its display name based on the field name.
  ///
  /// [fieldName] - The JSON key name (e.g., 'district_id', 'court_complex_id')
  /// [uuidValue] - The UUID string to resolve
  ///
  /// Returns the resolved name, or the original UUID if resolution fails.
  static Future<String> resolve(String fieldName, String uuidValue) async {
    // Check cache first
    final cacheKey = '${fieldName}_$uuidValue';
    if (_cache.containsKey(cacheKey)) {
      return _cache[cacheKey]!;
    }

    try {
      final displayName = await _resolveFromDatabase(fieldName, uuidValue);
      _cache[cacheKey] = displayName;
      return displayName;
    } catch (e) {
      // If resolution fails, return the original UUID
      return uuidValue;
    }
  }

  /// Internal method to resolve UUID from database based on field naming conventions.
  static Future<String> _resolveFromDatabase(
    String fieldName,
    String uuidValue,
  ) async {
    // Resolve if field ends with '_id' or is a known FK field (e.g., 'case_type')
    if (!fieldName.endsWith('_id') && _getFieldResolution(fieldName) == null) {
      return uuidValue;
    }

    // Map field names to their table and display column
    final resolution = _getFieldResolution(fieldName);
    if (resolution == null) {
      return uuidValue;
    }

    final tableName = resolution['table']!;
    final displayColumn = resolution['displayColumn']!;
    final idColumn = resolution['idColumn'] ?? 'id';

    // Partial sync: an old case (or other partly synced row) may not be on
    // this device yet.
    if (SyncToDriftAndSubscribe.scopedTables.contains(tableName)) {
      await SyncOnDemand.ensureRows(tableName, [uuidValue]);
    }

    // Query the database for the display name
    final result = await _db
        .customSelect(
          'SELECT $displayColumn FROM $tableName WHERE $idColumn = ?',
          variables: [Variable.withString(uuidValue)],
        )
        .getSingleOrNull();

    if (result != null) {
      final name = result.data[displayColumn] as String?;
      return name ?? uuidValue;
    }

    // If not found, return original UUID
    return uuidValue;
  }

  /// Maps field names to their table and display column information.
  ///
  /// Returns null if the field is not a recognized foreign key.
  static Map<String, String>? _getFieldResolution(String fieldName) {
    final fieldLower = fieldName.toLowerCase();

    // District foreign keys
    if (fieldLower == 'district_id') {
      return {
        'table': 'district',
        'displayColumn': 'district_name',
        'idColumn': 'id',
      };
    }

    // Court Complex foreign keys
    if (fieldLower == 'court_complex_id') {
      return {
        'table': 'court_complex',
        'displayColumn': 'court_complex_name',
        'idColumn': 'id',
      };
    }

    // Firm foreign keys
    if (fieldLower == 'firm_id') {
      return {'table': 'firms', 'displayColumn': 'firm_name', 'idColumn': 'id'};
    }

    // Case Type foreign keys
    if (fieldLower == 'case_type') {
      return {
        'table': 'case_type',
        'displayColumn': 'case_type_name',
        'idColumn': 'id',
      };
    }

    // Organization foreign keys
    if (fieldLower == 'applicant_org_id' || fieldLower == 'respondent_org_id') {
      return {
        'table': 'organization',
        'displayColumn': 'org_name',
        'idColumn': 'id',
      };
    }

    // User foreign keys (action_by, approved_by, denied_by, etc.)
    if (fieldLower == 'action_by' ||
        fieldLower == 'approved_by' ||
        fieldLower == 'denied_by' ||
        fieldLower == 'entry_by' ||
        fieldLower == 'assigned_to' ||
        fieldLower == 'task_created_by' ||
        fieldLower == 'created_by' ||
        fieldLower == 'applicant_advocate_id' ||
        fieldLower == 'respondent_advocate_id') {
      return {'table': 'users', 'displayColumn': 'name', 'idColumn': 'id'};
    }

    // Client foreign keys
    if (fieldLower == 'client_id' ||
        fieldLower == 'applicant_client_id' ||
        fieldLower == 'respondent_client_id') {
      return {'table': 'clients', 'displayColumn': 'name', 'idColumn': 'id'};
    }

    // Designation foreign keys
    if (fieldLower == 'designation_id') {
      return {
        'table': 'designation',
        'displayColumn': 'designation_name',
        'idColumn': 'id',
      };
    }

    // Case foreign keys
    if (fieldLower == 'case_id') {
      return {
        'table': 'cases',
        'displayColumn': 'case_number',
        'idColumn': 'id',
      };
    }

    // Time Slot foreign keys
    if (fieldLower == 'time_slot_id') {
      return {
        'table': 'time_slot',
        'displayColumn': 'time_slot_string',
        'idColumn': 'id',
      };
    }

    return null;
  }

  /// Clears the resolution cache.
  /// Call this when data changes significantly (e.g., after sync).
  static void clearCache() {
    _cache.clear();
  }

  /// Resolves all UUID fields in a map of data.
  ///
  /// This is a convenience method for batch processing approval data.
  ///
  /// [data] - Map of field names to values
  ///
  /// Returns a new map with UUID fields resolved to their display names.
  static Future<Map<String, dynamic>> resolveAll(
    Map<String, dynamic> data,
  ) async {
    final resolved = <String, dynamic>{};

    for (final entry in data.entries) {
      final fieldName = entry.key;
      final value = entry.value;

      // If value is a UUID-like string, resolve it when:
      // 1. Field ends with '_id' (standard FK convention), OR
      // 2. Field is a known non-_id FK (e.g., 'case_type')
      final isKnownField = _getFieldResolution(fieldName) != null;
      if (value is String &&
          value.length > 20 &&
          _isUuidFormat(value) &&
          (fieldName.endsWith('_id') || isKnownField)) {
        resolved[fieldName] = await resolve(fieldName, value);
        // Preserve original UUID in a _raw field for specialized lookups
        resolved['${fieldName}_raw'] = value;
      } else {
        resolved[fieldName] = value;
      }
    }

    return resolved;
  }

  /// Checks if a string looks like a UUID.
  static bool _isUuidFormat(String value) {
    // Basic UUID format check (8-4-4-4-12 hex characters)
    final uuidRegex = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      caseSensitive: false,
    );
    return uuidRegex.hasMatch(value);
  }
}
