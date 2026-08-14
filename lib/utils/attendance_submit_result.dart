class AttendanceSubmitResult {
  final bool success;
  final bool storedLocally;
  final String? errorMessage;

  const AttendanceSubmitResult._({
    required this.success,
    this.storedLocally = false,
    this.errorMessage,
  });

  factory AttendanceSubmitResult.succeeded() =>
      const AttendanceSubmitResult._(success: true);

  factory AttendanceSubmitResult.storedLocally() =>
      const AttendanceSubmitResult._(success: true, storedLocally: true);

  factory AttendanceSubmitResult.failed(String message) =>
      AttendanceSubmitResult._(success: false, errorMessage: message);
}
