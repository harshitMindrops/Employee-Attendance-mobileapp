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

  final String? faceId;

  const EmployeeModel({
    required this.name,
    this.faceJpg,
    this.templates,
    this.employeeId,
    this.id,
    this.phone,
    this.photo,
    this.shiftTime,
    this.faceId,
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
      faceId: data['face_id'],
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
      'face_id': faceId,
    };
  }
}
