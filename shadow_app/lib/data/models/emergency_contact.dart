/// An emergency contact — either a user-added guardian (deletable) or a
/// compulsory India-wide number (112/100/108/1091/1098/101, non-deletable).
library;

class EmergencyContact {
  const EmergencyContact({
    this.id,
    required this.name,
    required this.phone,
    this.deletable = true,
    this.sortOrder = 0,
  });

  final int? id;
  final String name;
  final String phone;
  final bool deletable;
  final int sortOrder;

  bool get isEmergencyNumber => !deletable;

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'name': name,
        'phone': phone,
        'deletable': deletable ? 1 : 0,
        'sort_order': sortOrder,
      };

  factory EmergencyContact.fromMap(Map<String, Object?> map) {
    return EmergencyContact(
      id: map['id'] as int?,
      name: map['name'] as String,
      phone: map['phone'] as String,
      deletable: (map['deletable'] as int? ?? 1) == 1,
      sortOrder: (map['sort_order'] as int?) ?? 0,
    );
  }
}