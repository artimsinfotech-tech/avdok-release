import 'dart:convert';

import 'package:avdok/models/firm_model.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _firmJson() => {
  'id': 'firm-id',
  'created_at': '2026-10-27T09:00:00.000Z',
  'firm_name': 'Example Firm',
  'owner_id': 'owner-id',
};

void main() {
  test('older firm records do not require email, phone or website', () {
    final firm = FirmModel.fromJson(_firmJson());

    expect(firm.email, isNull);
    expect(firm.phone, isNull);
    expect(firm.website, isNull);
  });

  test('firm contact details survive JSON encoding and decoding', () {
    final firm = FirmModel.fromJson({
      ..._firmJson(),
      'email': 'office@example.com',
      'phone': '+91 98765 43210',
      'website': 'https://example.com',
    });
    final encoded = jsonEncode(firm.toJson());
    final restored = FirmModel.fromJson(
      jsonDecode(encoded) as Map<String, dynamic>,
    );

    expect(restored.email, 'office@example.com');
    expect(restored.phone, '+91 98765 43210');
    expect(restored.website, 'https://example.com');
    expect(restored.toJson()['email'], 'office@example.com');
    expect(restored.toJson()['phone'], '+91 98765 43210');
    expect(restored.toJson()['website'], 'https://example.com');
  });

  test('copyWith preserves contact details when other firm data changes', () {
    final firm = FirmModel.fromJson({
      ..._firmJson(),
      'email': 'office@example.com',
      'phone': '+91 98765 43210',
      'website': 'https://example.com',
    });
    final updated = firm.copyWith(firmName: 'Updated Firm');

    expect(updated.email, firm.email);
    expect(updated.phone, firm.phone);
    expect(updated.website, firm.website);
    expect(updated.firmName, 'Updated Firm');
  });

  test('copyWith updates all contact fields', () {
    final firm = FirmModel.fromJson(_firmJson()).copyWith(
      email: 'new@example.com',
      phone: '+91 91234 56780',
      website: 'https://new.example.com',
    );

    expect(firm.email, 'new@example.com');
    expect(firm.phone, '+91 91234 56780');
    expect(firm.website, 'https://new.example.com');
  });

  test('nullable contact details are serialized for clearing saved values', () {
    final firm = FirmModel.fromJson({
      ..._firmJson(),
      'email': null,
      'phone': null,
      'website': null,
    });

    expect(firm.phone, isNull);
    expect(firm.toJson(), containsPair('email', null));
    expect(firm.toJson(), containsPair('phone', null));
    expect(firm.toJson(), containsPair('website', null));
  });
}
