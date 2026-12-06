class MembershipStatus {
  MembershipStatus(this.data, {DateTime? now}) {
    final dubai = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 4));
    today = DateTime.utc(dubai.year, dubai.month, dubai.day);
  }
  final Map data;
  late final DateTime today;
  DateTime? date(Object? value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    return parsed == null
        ? null
        : DateTime.utc(parsed.year, parsed.month, parsed.day);
  }

  DateTime? get end => date(data['end_exclusive']);
  int? get days => end?.difference(today).inDays;
  int? get daysUntilLastValidDay {
    final remaining = days;
    return remaining == null ? null : remaining - 1;
  }

  bool matchesFilter(String filter) {
    if (filter == 'active') {
      return status == 'active' || status == 'expiring_soon';
    }
    if (filter == 'expiring_soon') {
      return status == 'expiring_soon';
    }
    return status == filter;
  }

  String get status {
    if (data['deleted_at'] != null) return 'deleted';
    final raw = data['status']?.toString() ?? 'draft';
    if (raw != 'active') return raw;
    final untilExpiry = daysUntilLastValidDay;
    if (untilExpiry != null && untilExpiry < 0) return 'expired';
    if (untilExpiry != null && untilExpiry <= 7) return 'expiring_soon';
    return raw;
  }

  String get countdown {
    if (status == 'paused') {
      return 'Paused · resumes on the planned date, see the membership history';
    }
    if (status == 'deleted' ||
        status == 'cancelled' ||
        status == 'draft' ||
        status == 'pending_activation') {
      return '';
    }
    if (status == 'scheduled_renewal') {
      final start = date(data['start_date']);
      if (start != null && start.isAfter(today)) {
        return 'Starts in ${start.difference(today).inDays} days';
      }
      return 'Awaiting activation';
    }
    final remaining = days;
    if (remaining == null) return 'Expiry date unavailable';
    if (remaining <= 0) {
      return remaining == 0
          ? 'Expired today'
          : 'Expired ${-remaining} days ago';
    }
    if (remaining == 1) return 'Last day today';
    return remaining == 2
        ? 'Expires in 1 day'
        : 'Expires in ${remaining - 1} days';
  }
}

String? whatsappPhone(String input) {
  var digits = input.replaceAll(RegExp(r'[\s()+.\-]'), '');
  if (digits.startsWith('00')) digits = digits.substring(2);
  // Local UAE mobile numbers; international numbers keep their country code.
  if (RegExp(r'^05\d{8}$').hasMatch(digits)) {
    digits = '971${digits.substring(1)}';
  }
  if (!RegExp(r'^[1-9]\d{7,14}$').hasMatch(digits)) return null;
  return digits;
}
