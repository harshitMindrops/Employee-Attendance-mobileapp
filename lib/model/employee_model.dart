import 'dart:typed_data';

class EmployeeModel {
  final String name;
  final Uint8List?
  faceJpg; // Made nullable to handle cases where face extraction fails
  final Uint8List? templates; // Made nullable
  final String? employeeId;
  final String? id;
  final String? phone;
  final String? photo;
  final String? shiftTime;

  const EmployeeModel({
    required this.name,
    this.faceJpg,
    this.templates,
    this.employeeId,
    this.id,
    this.phone,
    this.photo,
    this.shiftTime,
  });

  factory EmployeeModel.fromMap(Map<String, dynamic> data) {
    return EmployeeModel(
      name: data['name'] ?? '',
      faceJpg: data['faceJpg'],
      templates: data['templates'],
      employeeId: data['employeeId'],
      id: data['id'],
      phone: data['phone'],
      photo: data['photo'],
      shiftTime: data['shift_time'],
    );
  }

  Map<String, Object?> toMap() {
    return {
      'name': name,
      'faceJpg': faceJpg,
      'templates': templates,
      'employeeId': employeeId,
      'id': id,
      'phone': phone,
      'photo': photo,
      'shift_time': shiftTime,
    };
  }
}
