/// Pause allowance arithmetic for one membership. It mirrors the server rules
/// in `transition_subscription`: the allowance may be used in several pauses
/// or all at once, and each pause has a planned resume date.
class PausePlan {
  PausePlan(this.membership, List<Map> pauses)
      : pauses = [
          ...pauses
        ]..sort((a, b) => '${a['start_date']}'.compareTo('${b['start_date']}'));

  final Map membership;
  final List<Map> pauses;

  static DateTime? day(Object? value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    return parsed == null
        ? null
        : DateTime.utc(parsed.year, parsed.month, parsed.day);
  }

  int get allowance => membership['pause_allowance'] as int? ?? 0;

  /// The pause that has not resumed yet, if any.
  Map? get open => pauses.where((p) => p['resume_date'] == null).firstOrNull;

  /// Days used by finished pauses.
  int get used => pauses.fold(0, (total, p) {
        final start = day(p['start_date']), end = day(p['resume_date']);
        return start == null || end == null
            ? total
            : total + end.difference(start).inDays;
      });

  /// Days the open (or scheduled) pause will use as planned.
  int get openDays => openPlannedDays ?? 0;

  /// Days available for a pause, not counting the open pause. This is the
  /// longest the open pause may be changed to, or the longest a new pause
  /// may be when none is open.
  int get remaining => allowance - used < 0 ? 0 : allowance - used;

  /// Days used by finished pauses plus the open pause as planned.
  int get usedWithOpen => used + openDays;

  /// Days still free once the open pause runs as planned.
  int get left => allowance - usedWithOpen < 0 ? 0 : allowance - usedWithOpen;

  /// True when the open pause starts after [today], so it has not begun yet.
  bool scheduled(DateTime today) {
    final start = day(open?['start_date']);
    return start != null && start.isAfter(today);
  }

  /// Day after the last valid membership day, as stored on the server.
  DateTime? get endExclusive => day(membership['end_exclusive']);

  /// The last day a pause starting on [start] may cover.
  DateTime? maxPauseLastDay(DateTime start) =>
      remaining <= 0 ? null : start.add(Duration(days: remaining - 1));

  /// The new last valid day after a new pause of [days] days, whatever day
  /// it starts on (past, today or future).
  DateTime? lastDayAfterPause(int days) =>
      endExclusive?.add(Duration(days: days - 1));

  /// The last valid day before any change.
  DateTime? get currentLastDay =>
      endExclusive?.subtract(const Duration(days: 1));

  /// Planned length of the open pause, if it has a planned resume date.
  int? get openPlannedDays {
    final start = day(open?['start_date']);
    final planned = day(open?['intended_resume_date']);
    return start == null || planned == null
        ? null
        : planned.difference(start).inDays;
  }

  /// Changing the open pause to last [days] days in total: the new resume
  /// day and the new last valid membership day.
  ({DateTime resumeOn, DateTime lastDay})? changeOpenPause(int days) {
    final start = day(open?['start_date']), end = endExclusive;
    if (start == null || end == null || days <= 0) return null;
    final base = end.subtract(Duration(days: openPlannedDays ?? 0));
    return (
      resumeOn: start.add(Duration(days: days)),
      lastDay: base.add(Duration(days: days - 1)),
    );
  }

  /// For resuming the open pause on [resumeOn]: the pause days that count
  /// and the resulting last valid day. Resuming on (or before) the start
  /// day calls the pause off: 0 days, and the expiry returns to what it was
  /// before the pause.
  ({DateTime resumeOn, int days, DateTime lastDay})? resume(DateTime resumeOn,
      {bool administrator = false, DateTime? today}) {
    final pause = open, end = endExclusive;
    final start = day(pause?['start_date']);
    if (pause == null || end == null || start == null) return null;
    final planned = day(pause['intended_resume_date']);
    var effective = resumeOn.isBefore(start) ? start : resumeOn;
    // A future date schedules the resume and may move the planned date
    // either way; a past date cannot go beyond the planned resume.
    final scheduledResume = today != null && effective.isAfter(today);
    if (!scheduledResume && planned != null && effective.isAfter(planned)) {
      effective = planned;
    }
    final cap = start.add(Duration(days: remaining));
    if (!administrator && effective.isAfter(cap)) effective = cap;
    // A planned pause is already included in end_exclusive; an unplanned
    // (older) open pause is not.
    final base = planned == null
        ? end
        : end.subtract(Duration(days: planned.difference(start).inDays));
    final days = effective.difference(start).inDays;
    return (
      resumeOn: effective,
      days: days,
      lastDay: base.add(Duration(days: days - 1)),
    );
  }
}
