/// Which columns of which tables are end-to-end encrypted.
///
/// Every column listed under [E2eeFields.tables] holds its own ciphertext on
/// the server (see E2eeRows; the four that were not text are jsonb there
/// and hold it as a JSON string). Every other
/// column stays plaintext because a server function, cron job, RLS policy,
/// plan limit, FY retention or partial sync needs it. See
/// docs/e2ee/DESIGN.md §4 before changing anything here: adding a column
/// that a server function reads breaks that function for encrypted firms.
///
/// Column names are the Supabase names, which are also the local Drift
/// column names of these tables.
class E2eeTableSpec {
  const E2eeTableSpec({
    required this.encrypted,
    this.json = const {},
    this.timestamps = const {},
    this.search = const [],
  });

  /// Encrypted columns (one ciphertext each).
  final Set<String> encrypted;

  /// Encrypted columns whose value is JSON (a map/list): encrypted as the
  /// decoded JSON, exactly as PostgREST returns it for a plaintext firm.
  final Set<String> json;

  /// Encrypted columns that are dates: encrypted as ISO 8601 UTC strings.
  final Set<String> timestamps;

  /// Columns whose text feeds the row's server-side search tokens.
  final List<String> search;
}

class E2eeFields {
  E2eeFields._();

  /// Server column holding the search tokens (cases only).
  static const searchColumn = 'search_tokens';

  static const Map<String, E2eeTableSpec> tables = {
    'cases': E2eeTableSpec(
      encrypted: {
        'state',
        'district',
        'case_filling_date',
        'court',
        'high_court',
        'bench',
        'tribunal',
        'sub_bench',
        'tribunal_location',
        'court_complex',
        'case_number',
        'case_type',
        'cnr_number',
        'court_proceeding',
        'decision_date',
        'verdict',
        'applicant_advocate_name',
        'respondent_advocate_name',
        'court_number',
        'judge',
        'case_filling_type',
        'diary_no',
        'applicant_name',
        'respondent_name',
        'applicant_address',
        'respondent_address',
        'applicant_contact_number',
        'respondent_contact_number',
        'applicant_advocate_logs',
        'respondent_advocate_logs',
        'police_station',
        'investigation_officer',
        'under_section',
        'fir_number',
        'investigation_officer_contact_number',
      },
      json: {'applicant_advocate_logs', 'respondent_advocate_logs'},
      timestamps: {'case_filling_date', 'decision_date'},
      search: [
        'case_number',
        'cnr_number',
        'diary_no',
        'applicant_name',
        'respondent_name',
      ],
    ),
    'hearing_date': E2eeTableSpec(encrypted: {'summary', 'hearing_mode'}),
    'tasks': E2eeTableSpec(encrypted: {'task_details'}),
    'assigned_task': E2eeTableSpec(
      encrypted: {'submission_message', 'redo_reason', 'logs'},
      json: {'logs'},
    ),
    // Amounts the server computes with stay plaintext: grand_total and
    // receipt_amount (client balance, receipt amounts), payment_amount and
    // per_invoice_payment of receipts, payment_amount and
    // credit_payment_history of expenses (credit paid amount).
    'invoice': E2eeTableSpec(
      encrypted: {
        'items',
        'tds_percentage',
        'bank_details',
        'file_number',
        'sourcing_person_name',
        'loan_account_number',
        'customer_phone_number',
        'sourcing_person_phone_number',
        'subject',
        'reference_details',
      },
      json: {'items'},
    ),
    'receipt_payment': E2eeTableSpec(encrypted: {'summary'}),
    // The daily cron writes recurring expenses in plaintext (a server job);
    // an app save of such an expense stores it encrypted.
    'expenses': E2eeTableSpec(
      encrypted: {
        'expence_details',
        'expence_amount',
        'transaction_id',
        'upi_app',
      },
    ),
    // recurring_expense_header stays plaintext: the cron reads it.
    // denied_reason stays plaintext: the server writes it when an
    // employee's pending requests are auto-denied on termination.
    'global_approval': E2eeTableSpec(
      encrypted: {'description', 'new_data', 'old_data'},
    ),
    'logs': E2eeTableSpec(encrypted: {'description', 'error_message'}),
  };

  /// Whether [table] has encrypted columns.
  static bool isEncrypted(String table) => tables.containsKey(table);

  /// Whether [data] (a full or partial row of [table]) sets any encrypted
  /// column.
  static bool touchesEncrypted(String table, Map<String, dynamic> data) {
    final spec = tables[table];
    if (spec == null) return false;
    return data.keys.any(spec.encrypted.contains);
  }
}
