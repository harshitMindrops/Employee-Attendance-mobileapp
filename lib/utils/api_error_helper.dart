import 'dart:async';
import 'dart:io';

/// Generous timeouts so slow networks can complete without premature cancellation.
const Duration kUploadTimeout = Duration(seconds: 120);
const Duration kAttendanceTimeout = Duration(seconds: 90);
const Duration kImageDownloadTimeout = Duration(seconds: 60);
const Duration kModelDownloadTimeout = Duration(minutes: 5);

String userFriendlyApiError(Object error) {
  if (error is TimeoutException) {
    return 'Request timed out. Please check your internet connection and try again.';
  }
  if (error is SocketException) {
    return 'No internet connection. Please check your network.';
  }

  final message = error.toString();
  if (message.contains('SocketException') ||
      message.contains('Failed host lookup') ||
      message.contains('Network is unreachable')) {
    return 'No internet connection. Please check your network.';
  }
  if (message.contains('TimeoutException')) {
    return 'Request timed out. Please check your internet connection and try again.';
  }
  if (message.contains('Connection refused') ||
      message.contains('Connection reset')) {
    return 'Unable to reach the server. Please try again later.';
  }

  return 'Something went wrong. Please try again.';
}
