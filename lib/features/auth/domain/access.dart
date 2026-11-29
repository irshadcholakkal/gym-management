enum GymRole { owner, admin, manager, trainer, receptionist, staff }

enum WorkspaceSection {
  overview('/', 'Overview'),
  members('/members', 'Members'),
  packages('/packages', 'Packages'),
  memberships('/subscriptions', 'Memberships'),
  payments('/payments', 'Payments'),
  receipts('/receipts', 'Receipts'),
  reports('/reports', 'Reports'),
  team('/employees', 'Team'),
  notifications('/notifications', 'Notifications'),
  sync('/sync', 'Sync center'),
  settings('/settings', 'Settings');

  const WorkspaceSection(this.path, this.label);
  final String path, label;
  String get option => 'section_$name';
}

class GymAccess {
  const GymAccess({
    required this.gymId,
    required this.userId,
    required this.name,
    required this.gymName,
    required this.role,
    this.options = const {},
  });
  final String gymId, userId, name, gymName;
  final GymRole role;
  final Map<String, bool> options;
  bool enabled(String key) => role == GymRole.owner || options[key] != false;
  String get permissionKey {
    final legacy = ['edit_members', 'operations', 'discounts', 'administration']
        .map((key) => enabled(key) ? '1' : '0')
        .join();
    final sections = WorkspaceSection.values
        .map((section) => enabled(section.option) ? '1' : '0');
    return sections.contains('0') ? '$legacy-${sections.join()}' : legacy;
  }

  bool get administer =>
      (role == GymRole.owner || role == GymRole.admin) &&
      enabled('administration');
  bool get finances =>
      (role == GymRole.owner ||
          role == GymRole.admin ||
          role == GymRole.manager ||
          role == GymRole.receptionist) &&
      enabled('operations');
  bool get editMembers =>
      canOpen(WorkspaceSection.members) && finances && enabled('edit_members');
  bool get canDiscount =>
      finances &&
      (role == GymRole.owner ||
          role == GymRole.admin ||
          role == GymRole.manager) &&
      enabled('discounts');
  bool canOpen(WorkspaceSection section) =>
      enabled(section.option) &&
      switch (section) {
        WorkspaceSection.team || WorkspaceSection.settings => administer,
        WorkspaceSection.packages ||
        WorkspaceSection.payments ||
        WorkspaceSection.receipts ||
        WorkspaceSection.reports =>
          finances,
        WorkspaceSection.members ||
        WorkspaceSection.memberships =>
          finances || role == GymRole.trainer,
        _ => true,
      };

  String get workspaceHome =>
      WorkspaceSection.values.where(canOpen).firstOrNull?.path ??
      '/workspace-empty';

  bool allows(String path) => WorkspaceSection.values
      .where((section) =>
          path == section.path ||
          (section.path != '/' && path.startsWith('${section.path}/')))
      .every(canOpen);

  /// Persisted as the last server-verified access so a network failure on a
  /// later launch can restore the workspace instead of locking the user out.
  Map<String, dynamic> toJson() => {
        'gym_id': gymId,
        'user_id': userId,
        'name': name,
        'gym_name': gymName,
        'role': role.name,
        'options': options,
      };

  static GymAccess? fromJson(Object? json) {
    if (json is! Map) return null;
    final gymId = json['gym_id'], userId = json['user_id'];
    if (gymId is! String || userId is! String) return null;
    try {
      return GymAccess(
        gymId: gymId,
        userId: userId,
        name: json['name'] as String? ?? 'Team member',
        gymName: json['gym_name'] as String? ?? 'Gym',
        role: GymRole.values.byName(json['role'] as String),
        options: Map<String, bool>.from(json['options'] as Map? ?? {}),
      );
    } catch (_) {
      return null;
    }
  }
}
