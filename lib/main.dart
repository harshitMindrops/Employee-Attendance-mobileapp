import 'dart:convert';
import 'dart:io';
import 'package:attendance_app/config/env_config.dart';
import 'package:attendance_app/service/Notification_services.dart';
import 'package:attendance_app/service/update_resume_checker.dart';
import 'package:attendance_app/view/Screen/SplashScreen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:open_file/open_file.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Load environment variables
  try {
    await dotenv.load(fileName: "assets/.env");
    // await dotenv.load(fileName: "assets/.env.staging");
    print('Environment variables loaded successfully');
  } catch (e) {
    print('Error loading .env file: $e');
    print(
      'WARNING: Using fallback base URL. Please ensure assets/.env exists with BASE_URL configured.',
    );
    // Continue with default values if .env file is missing
  }

  await NotificationService().initialize();

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mindrops Attendance',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        primaryColor: const Color(0xFF5097C9),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF5097C9),
          primary: const Color(0xFF5097C9),
        ),
        visualDensity: VisualDensity.adaptivePlatformDensity,
        scaffoldBackgroundColor: Colors.white,
      ),
      home:
          const HomeScreen(), // Wrap SplashScreen in HomeScreen for update check
      debugShowCheckedModeBanner: false,
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  _HomeScreenState createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isUpdateCheckComplete = false;

  @override
  void initState() {
    super.initState();
    _checkForUpdate();
  }

  Future<void> _checkForUpdate() async {
    bool canProceedToApp = true;
    try {
      final versionService = VersionService();
      final updateInfo = await versionService.checkForUpdate();
      print('Update Info: $updateInfo'); // For debugging

      if (versionService.isUpdateRequired(
        updateInfo['currentVersion'] ?? '0.0.0',
        updateInfo['latestVersion'] ?? '0.0.0',
      )) {
        final forceUpdate = updateInfo['forceUpdate'] ?? false;
        if (mounted) {
          final hasPending = await hasPendingInstall();
          final action =
              hasPending
                  ? await UpdateDialog.showPendingInstall(
                    context: context,
                    latestVersion: updateInfo['latestVersion'] ?? '0.0.0',
                    apkUrl: updateInfo['apkUrl'] ?? '',
                    forceUpdate: forceUpdate,
                  )
                  : await UpdateDialog.show(
                    context: context,
                    currentVersion: updateInfo['currentVersion'] ?? '0.0.0',
                    latestVersion: updateInfo['latestVersion'] ?? '0.0.0',
                    message:
                        updateInfo['message'] ??
                        'A new version is available. Please update.',
                    apkUrl: updateInfo['apkUrl'] ?? '',
                    forceUpdate: forceUpdate,
                  );

          if (forceUpdate &&
              action != UpdateAction.installerOpened &&
              action != UpdateAction.pendingInstall) {
            canProceedToApp = false;
          }
        }
      }
    } catch (e) {
      print('Update check failed: $e');
      // Silently fail - don't block app launch on update check failure
    } finally {
      if (mounted && canProceedToApp) {
        setState(() {
          _isUpdateCheckComplete = true; // Mark update check as complete
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SplashScreen(isUpdateCheckComplete: _isUpdateCheckComplete);
  }
}

// VersionService (unchanged from your original code)
class VersionService {
  String get versionUrl {
    final base =
        EnvConfig.baseUrl.endsWith('/')
            ? EnvConfig.baseUrl.substring(0, EnvConfig.baseUrl.length - 1)
            : EnvConfig.baseUrl;
    return '$base/api/files/version/version.json';
  }

  Future<Map<String, dynamic>> checkForUpdate() async {
    try {
      PackageInfo packageInfo = await PackageInfo.fromPlatform();
      String currentVersion = packageInfo.version;
      print('Current Version: $currentVersion');

      final response = await http
          .get(Uri.parse(versionUrl))
          .timeout(const Duration(seconds: 3));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        print("Data: $data");
        return {
          'currentVersion': currentVersion,
          'latestVersion': data['versionName'],
          'apkUrl': data['apkUrl'],
          'forceUpdate': data['forceUpdate'],
          'message': data['message'],
        };
      } else {
        throw Exception('Failed to fetch version info: ${response.statusCode}');
      }
    } catch (e) {
      print('Error checking for update: $e');
      return {
        'currentVersion': '1.0.0',
        'latestVersion': '1.0.0',
        'apkUrl': '',
        'forceUpdate': false,
        'message': '',
      };
    }
  }

  bool isUpdateRequired(String currentVersion, String latestVersion) {
    final current = currentVersion.split('.').map(int.parse).toList();
    final latest = latestVersion.split('.').map(int.parse).toList();
    final maxLength =
        current.length > latest.length ? current.length : latest.length;

    for (int i = 0; i < maxLength; i++) {
      final currentPart = i < current.length ? current[i] : 0;
      final latestPart = i < latest.length ? latest[i] : 0;
      if (latestPart > currentPart) return true;
      if (latestPart < currentPart) return false;
    }
    return false;
  }
}

enum UpdateAction { later, installerOpened, pendingInstall, failed }

// Enhanced UpdateDialog with download and installation
class UpdateDialog {
  static Future<UpdateAction> show({
    required BuildContext context,
    required String currentVersion,
    required String latestVersion,
    required String message,
    required String apkUrl,
    required bool forceUpdate,
  }) async {
    final action = await showDialog<UpdateAction>(
      context: context,
      barrierDismissible: !forceUpdate,
      builder:
          (dialogContext) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            title: Row(
              children: [
                Icon(
                  Icons.system_update,
                  color: Theme.of(context).primaryColor,
                ),
                const SizedBox(width: 8),
                const Text('Update Available'),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(message, style: const TextStyle(fontSize: 14)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Current Version',
                            style: TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                          Text(
                            currentVersion,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.arrow_forward, size: 20),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'New Version',
                            style: TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                          Text(
                            latestVersion,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: Theme.of(context).primaryColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            actions: [
              if (!forceUpdate)
                TextButton(
                  onPressed:
                      () => Navigator.pop(dialogContext, UpdateAction.later),
                  child: const Text('Later'),
                ),
              ElevatedButton.icon(
                onPressed: () async {
                  final result = await _downloadAndInstallApk(
                    context,
                    apkUrl,
                    latestVersion,
                  );
                  if (dialogContext.mounted) {
                    Navigator.pop(dialogContext, result);
                  }
                },
                icon: const Icon(Icons.download),
                label: const Text('Update Now'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).primaryColor,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
    );
    return action ?? UpdateAction.later;
  }

  static Future<UpdateAction> showPendingInstall({
    required BuildContext context,
    required String latestVersion,
    required String apkUrl,
    required bool forceUpdate,
  }) async {
    final pendingVersion = await getPendingInstallVersion() ?? latestVersion;
    final action = await showDialog<UpdateAction>(
      context: context,
      barrierDismissible: !forceUpdate,
      builder:
          (dialogContext) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            title: const Text('Installation Pending'),
            content: Text(
              'Version $pendingVersion was downloaded earlier, but installation is not complete yet.\n\nTap Continue to re-open installer and finish the update.',
            ),
            actions: [
              if (!forceUpdate)
                TextButton(
                  onPressed:
                      () => Navigator.pop(
                        dialogContext,
                        UpdateAction.pendingInstall,
                      ),
                  child: const Text('Later'),
                ),
              ElevatedButton.icon(
                onPressed: () async {
                  final result = await _downloadAndInstallApk(
                    context,
                    apkUrl,
                    latestVersion,
                  );
                  if (dialogContext.mounted) {
                    Navigator.pop(dialogContext, result);
                  }
                },
                icon: const Icon(Icons.system_update_alt),
                label: const Text('Continue Install'),
              ),
            ],
          ),
    );

    return action ?? UpdateAction.pendingInstall;
  }

  static Future<UpdateAction> _downloadAndInstallApk(
    BuildContext context,
    String apkUrl,
    String version,
  ) async {
    if (apkUrl.isEmpty) {
      _showError(context, 'APK URL is not available');
      return UpdateAction.failed;
    }

    // Check and request permissions
    if (Platform.isAndroid) {
      // Request install packages permission
      final installPermission =
          await Permission.requestInstallPackages.request();
      if (!installPermission.isGranted) {
        _showError(
          context,
          'Install permission is required to update the app. Please enable it in settings.',
        );
        return UpdateAction.failed;
      }

      // Request storage permission for Android 10 and below
      if (await _isAndroid10OrBelow()) {
        final storagePermission = await Permission.storage.request();
        if (!storagePermission.isGranted) {
          _showError(
            context,
            'Storage permission is required to download the update.',
          );
          return UpdateAction.failed;
        }
      }
    }

    try {
      // Get download directory
      Directory? downloadDir;
      if (Platform.isAndroid) {
        downloadDir = await getExternalStorageDirectory();
      } else {
        downloadDir = await getApplicationDocumentsDirectory();
      }

      if (downloadDir == null) {
        _showError(context, 'Could not access download directory');
        return UpdateAction.failed;
      }

      final fileName = 'app_update_$version.apk';
      final filePath = '${downloadDir.path}/$fileName';
      final file = File(filePath);

      // Delete existing file if present
      if (await file.exists()) {
        await file.delete();
      }

      // Use ValueNotifier for real-time progress updates
      final progressNotifier = ValueNotifier<double>(0.0);
      BuildContext? progressDialogContext;

      // Show progress dialog
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (progressContext) {
          progressDialogContext = progressContext;
          return ValueListenableBuilder<double>(
            valueListenable: progressNotifier,
            builder: (context, progress, _) {
              return AlertDialog(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (progress < 1.0) const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(
                      progress < 1.0
                          ? 'Downloading update... ${(progress * 100).toStringAsFixed(0)}%'
                          : 'Download complete. Opening installer…',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 14),
                    ),
                    const SizedBox(height: 16),
                    if (progress < 1.0)
                      LinearProgressIndicator(
                        value: progress,
                        backgroundColor: Colors.grey[300],
                        minHeight: 6,
                      )
                    else
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
              );
            },
          );
        },
      );

      // Download APK
      final dio = Dio();

      try {
        await dio.download(
          apkUrl,
          filePath,
          options: Options(
            followRedirects: true,
            maxRedirects: 5,
            receiveTimeout: const Duration(minutes: 5),
          ),
          onReceiveProgress: (received, total) {
            if (total != -1) {
              final progress = received / total;
              progressNotifier.value = progress;
              print(
                'Download progress: ${(progress * 100).toStringAsFixed(1)}%',
              );
            }
          },
        );

        // Mark download as complete
        progressNotifier.value = 1.0;
      } catch (e) {
        // Close dialog on error
        if (progressDialogContext != null && progressDialogContext!.mounted) {
          Navigator.pop(progressDialogContext!);
        }
        _showError(context, 'Download failed: ${e.toString()}');
        return UpdateAction.failed;
      }

      // Verify download quickly (before closing dialog)
      if (!await file.exists()) {
        if (progressDialogContext != null && progressDialogContext!.mounted) {
          Navigator.pop(progressDialogContext!);
        }
        _showError(context, 'Downloaded file not found');
        return UpdateAction.failed;
      }

      final fileSize = await file.length();
      if (fileSize < 1024) {
        if (progressDialogContext != null && progressDialogContext!.mounted) {
          Navigator.pop(progressDialogContext!);
        }
        _showError(context, 'Downloaded file appears to be corrupted');
        return UpdateAction.failed;
      }

      // Close progress dialog, then open installer immediately (no confirmation)
      if (progressDialogContext != null && progressDialogContext!.mounted) {
        Navigator.pop(progressDialogContext!);
      }

      if (!context.mounted) return UpdateAction.failed;

      try {
        // Open APK for installation
        final result = await OpenFile.open(
          filePath,
          type: 'application/vnd.android.package-archive',
        );

        if (result.type != ResultType.done) {
          if (context.mounted) {
            final errorMessage = result.message.toLowerCase();

            // Check for package conflict error
            if (errorMessage.contains('package conflicts') ||
                errorMessage.contains('packageconflicts') ||
                errorMessage.contains('conflicts with existing') ||
                errorMessage.contains('INSTALL_FAILED_CONFLICT')) {
              // Show specific dialog for package conflict
              _showPackageConflictDialog(context, filePath);
            } else {
              // Show generic error
              _showError(
                context,
                'Failed to open installer: ${result.message}',
              );
            }
          }
          return UpdateAction.failed;
        } else {
          // Save pending install flag for resume check
          await setPendingInstall(version);

          // Show persistent message to tap Install in system screen
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Please tap Install in the system screen to complete the update.',
                  style: const TextStyle(fontSize: 14),
                ),
                backgroundColor: Colors.green,
                duration: Duration(seconds: 6),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
          return UpdateAction.installerOpened;
        }
      } catch (e) {
        if (context.mounted) {
          final errorMessage = e.toString().toLowerCase();
          if (errorMessage.contains('package conflicts') ||
              errorMessage.contains('conflicts with existing')) {
            _showPackageConflictDialog(context, filePath);
          } else {
            _showError(
              context,
              'Failed to start installation: ${e.toString()}',
            );
          }
        }
        return UpdateAction.failed;
      }
    } catch (e) {
      _showError(context, 'Failed to download update: ${e.toString()}');
      print('Download error: $e');
      return UpdateAction.failed;
    }
  }

  static Future<bool> _isAndroid10OrBelow() async {
    if (!Platform.isAndroid) return false;
    try {
      final sdkInt = await File('/system/build.prop')
          .readAsLines()
          .then(
            (lines) =>
                lines
                    .firstWhere(
                      (line) => line.startsWith('ro.build.version.sdk='),
                    )
                    .split('=')[1],
          )
          .then(int.parse);
      return sdkInt <= 29; // Android 10 or below
    } catch (e) {
      print('Failed to get SDK version: $e');
      return false;
    }
  }

  static void _showError(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red,
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: 'Settings',
          textColor: Colors.white,
          onPressed: () => openAppSettings(),
        ),
      ),
    );
  }

  static void _showPackageConflictDialog(
    BuildContext context,
    String filePath,
  ) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder:
          (dialogContext) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            title: Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.orange),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Installation Conflict',
                    style: TextStyle(fontSize: 18),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'The update cannot be installed because it conflicts with the existing app.',
                    style: TextStyle(fontSize: 14),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.blue.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Solution:',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          '1. Uninstall the current app from your device\n'
                          '2. Then install the new version from the downloaded file\n'
                          '3. Or contact support if this is an in-place update',
                          style: TextStyle(fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Note: Make sure you have a backup of your data before uninstalling.',
                    style: TextStyle(
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                      color: Colors.grey,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              ElevatedButton.icon(
                onPressed: () async {
                  Navigator.pop(dialogContext);
                  // Try to open app settings for uninstall
                  await openAppSettings();
                  // Also show where the APK file is located
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'APK saved at: ${filePath.split('/').last}\n'
                          'Go to Settings > Apps to uninstall, then install the new version.',
                        ),
                        duration: const Duration(seconds: 5),
                        backgroundColor: Colors.blue,
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.settings),
                label: const Text('Open Settings'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
    );
  }
}
