import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../service/auth_service.dart';

class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  String _version = "Loading...";

  @override
  void initState() {
    super.initState();
    _getAppVersion();
  }

  Future<void> _getAppVersion() async {
    final PackageInfo packageInfo = await PackageInfo.fromPlatform();
    setState(() {
      _version = packageInfo.version;
    });
  }

  Future<void> _launchURL(String url) async {
    print('Attempting to launch URL: $url');
    try {
      final Uri uri = Uri.parse(url);
      print('Parsed URI: $uri');
      bool launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      print('Launch with externalApplication: $launched');
      if (!launched) {
        launched = await launchUrl(uri, mode: LaunchMode.platformDefault);
        print('Launch with platformDefault: $launched');
        if (!launched) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Could not launch $url')));
        }
      }
    } catch (e) {
      print('Error launching URL: $e');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: Unable to open website')));
    }
  }

  void _showLogoutDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          title: const Row(
            children: [
              Icon(Icons.logout, color: Color(0xFF0A683A)),
              SizedBox(width: 8),
              Text('Confirm Logout'),
            ],
          ),
          content: const Text.rich(
            TextSpan(
              text: 'Are you sure you want to ',
              children: [
                TextSpan(
                  text: 'logout',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0A683A),
                  ),
                ),
                TextSpan(text: '?'),
              ],
            ),
          ),
          actionsPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
          actions: [
            OutlinedButton(
              onPressed: () {
                Navigator.pop(dialogContext);
              },
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              onPressed: () async {
                Navigator.pop(dialogContext);
                await AuthService().signOut();
              },
              icon: const Icon(Icons.exit_to_app),
              label: const Text('Logout'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0A683A),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('About'),
        // actions: [
        //   IconButton(
        //     onPressed: _showLogoutDialog,
        //     icon: const Icon(Icons.logout),
        //     tooltip: 'Logout',
        //   ),
        // ],
        backgroundColor: const Color(0xFF1F2933),
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Center(
          // Added Center widget to wrap the entire column
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth:
                  600, // Optional: Limits max width for better readability on larger screens
            ),
            child: Column(
              children: [
                const CircleAvatar(
                  radius: 50,
                  backgroundColor: Color(0xFF0A683A),
                  child: Icon(
                    Icons.face_retouching_natural,
                    size: 60,
                    color: Colors.green,
                  ),
                ),
                const SizedBox(height: 24),
                const Text(
                  'Face Attendance App',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center, // Added text alignment
                ),
                Text(
                  'Version $_version',
                  style: const TextStyle(fontSize: 16, color: Colors.grey),
                  textAlign: TextAlign.center, // Added text alignment
                ),
                const SizedBox(height: 32),

                // About GVE section
                const Text(
                  'About G.V. ELECTRICALS',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0A683A),
                  ),
                  textAlign: TextAlign.center, // Added text alignment
                ),
                const SizedBox(height: 12),
                const Text(
                  'G.V. ELECTRICALS has been involved in some of the largest and most complex Electrical Business projects across the country for more than 35 years and has carried out various types of electrical installations for Low Tension as well as for High Tension upto 400 KV.',
                  style: TextStyle(fontSize: 14),
                  textAlign: TextAlign.center, // Added text alignment
                ),

                const SizedBox(height: 32),

                // Powered by section with logo
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 16.0),
                  child: Column(
                    // Changed from Row to Column for better centering
                    children: [
                      const Text(
                        'Powered By',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 16),
                      InkWell(
                        onTap: () => _launchURL('https://www.mindrops.com/'),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.transparent),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Image.asset(
                            'assets/images/mindrops_logo.png', // Replace with your logo asset path
                            height: 40,
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stackTrace) {
                              return const Text(
                                'LOGO',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.blue,
                                  decoration: TextDecoration.underline,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFeatureItem(IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        children: [
          Icon(icon, color: Colors.green),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 16),
              textAlign: TextAlign.center, // Added text alignment
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContactItem(IconData icon, String title, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center, // Center the row contents
        children: [
          Icon(icon, color: Colors.green),
          const SizedBox(width: 16),
          Column(
            crossAxisAlignment:
                CrossAxisAlignment.center, // Center the column contents
            children: [
              Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center, // Added text alignment
              ),
              Text(
                value,
                textAlign: TextAlign.center, // Added text alignment
              ),
            ],
          ),
        ],
      ),
    );
  }
}
