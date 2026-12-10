import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../database/database.dart';

/// Checks whether an employee has an active/configured salary structure.
bool isEmployeeSalaryConfigured(PerEmpSalaryData? salaryRow) {
  if (salaryRow == null) return false;
  final breakupJson = salaryRow.activeSalaryBreakup;
  if (breakupJson != null &&
      breakupJson.trim().isNotEmpty &&
      breakupJson.trim() != '[]') {
    try {
      final decoded = jsonDecode(breakupJson);
      if (decoded is List && decoded.isNotEmpty) {
        return true;
      }
    } catch (e) {
      debugPrint('Error decoding active salary breakup: $e');
    }
  }
  return (salaryRow.totalSalary ?? 0) > 0;
}
