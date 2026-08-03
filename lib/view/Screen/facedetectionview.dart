// import 'dart:async';
// import 'package:flutter/foundation.dart';
// import 'package:flutter/material.dart';
// import 'package:flutter/services.dart';
// import 'package:facesdk_plugin/facedetection_interface.dart';
// import 'package:facesdk_plugin/facesdk_plugin.dart';
// import 'package:shared_preferences/shared_preferences.dart';
//
// import '../../model/employee_model.dart';
//
// // ignore: must_be_immutable
// class FaceRecognitionView extends StatefulWidget {
//   final List<Person> personList;
//   FaceDetectionViewController? faceDetectionViewController;
//
//   FaceRecognitionView({super.key, required this.personList});
//
//   @override
//   State<StatefulWidget> createState() => FaceRecognitionViewState();
// }
//
// class FaceRecognitionViewState extends State<FaceRecognitionView> {
//   dynamic _faces;
//   double _livenessThreshold = 0;
//   double _identifyThreshold = 0;
//   bool _recognized = false;
//   String _identifiedName = "";
//   String _identifiedSimilarity = "";
//   String _identifiedLiveness = "";
//   String _identifiedYaw = "";
//   String _identifiedRoll = "";
//   String _identifiedPitch = "";
//   // ignore: prefer_typing_uninitialized_variables
//   var _identifiedFace;
//   // ignore: prefer_typing_uninitialized_variables
//   var _enrolledFace;
//   final _facesdkPlugin = FacesdkPlugin();
//   FaceDetectionViewController? faceDetectionViewController;
//
//   @override
//   void initState() {
//     super.initState();
//
//     loadSettings();
//   }
//
//   Future<void> loadSettings() async {
//     final prefs = await SharedPreferences.getInstance();
//     String? livenessThreshold = prefs.getString("liveness_threshold");
//     String? identifyThreshold = prefs.getString("identify_threshold");
//     setState(() {
//       _livenessThreshold = double.parse(livenessThreshold ?? "0.7");
//       _identifyThreshold = double.parse(identifyThreshold ?? "0.8");
//     });
//   }
//
//   Future<void> faceRecognitionStart() async {
//     final prefs = await SharedPreferences.getInstance();
//     var cameraLens = prefs.getInt("camera_lens");
//
//     setState(() {
//       _faces = null;
//       _recognized = false;
//     });
//
//     await faceDetectionViewController?.startCamera(cameraLens ?? 1);
//   }
//
//   Future<bool> onFaceDetected(faces) async {
//     if (_recognized == true) {
//       return false;
//     }
//
//     if (!mounted) return false;
//
//     setState(() {
//       _faces = faces;
//     });
//
//     bool recognized = false;
//     double maxSimilarity = -1;
//     String maxSimilarityName = "";
//     double maxLiveness = -1;
//     double maxYaw = -1;
//     double maxRoll = -1;
//     double maxPitch = -1;
//     // ignore: prefer_typing_uninitialized_variables
//     var enrolledFace, identifedFace;
//     if (faces.length > 0) {
//       var face = faces[0];
//       for (var person in widget.personList) {
//         double similarity =
//             await _facesdkPlugin.similarityCalculation(
//               face['templates'],
//               person.templates,
//             ) ??
//             -1;
//         if (maxSimilarity < similarity) {
//           maxSimilarity = similarity;
//           maxSimilarityName = person.name;
//           maxLiveness = face['liveness'];
//           maxYaw = face['yaw'];
//           maxRoll = face['roll'];
//           maxPitch = face['pitch'];
//           identifedFace = face['faceJpg'];
//           enrolledFace = person.faceJpg;
//         }
//       }
//
//       if (maxSimilarity > _identifyThreshold &&
//           maxLiveness > _livenessThreshold) {
//         recognized = true;
//       }
//     }
//
//     Future.delayed(const Duration(milliseconds: 100), () {
//       if (!mounted) return false;
//       setState(() {
//         _recognized = recognized;
//         _identifiedName = maxSimilarityName;
//         _identifiedSimilarity = maxSimilarity.toString();
//         _identifiedLiveness = maxLiveness.toString();
//         _identifiedYaw = maxYaw.toString();
//         _identifiedRoll = maxRoll.toString();
//         _identifiedPitch = maxPitch.toString();
//         _enrolledFace = enrolledFace;
//         _identifiedFace = identifedFace;
//       });
//       if (recognized) {
//         faceDetectionViewController?.stopCamera();
//         setState(() {
//           _faces = null;
//         });
//       }
//     });
//
//     return recognized;
//   }
//
//   @override
//   Widget build(BuildContext context) {
//     return WillPopScope(
//       onWillPop: () async {
//         faceDetectionViewController?.stopCamera();
//         return true;
//       },
//       child: Scaffold(
//         appBar: AppBar(
//           title: const Text('Face Recognition'),
//           toolbarHeight: 70,
//           centerTitle: true,
//         ),
//         body: Stack(
//           children: <Widget>[
//             FaceDetectionView(faceRecognitionViewState: this),
//             SizedBox(
//               width: double.infinity,
//               height: double.infinity,
//               child: CustomPaint(
//                 painter: FacePainter(
//                   faces: _faces,
//                   livenessThreshold: _livenessThreshold,
//                 ),
//               ),
//             ),
//             Visibility(
//               visible: _recognized,
//               child: Container(
//                 width: double.infinity,
//                 height: double.infinity,
//                 color: Theme.of(context).colorScheme.background,
//                 child: Column(
//                   mainAxisAlignment: MainAxisAlignment.start,
//                   children: [
//                     const SizedBox(height: 10),
//                     Row(
//                       mainAxisAlignment: MainAxisAlignment.spaceEvenly,
//                       children: <Widget>[
//                         _enrolledFace != null
//                             ? Column(
//                               children: [
//                                 ClipRRect(
//                                   borderRadius: BorderRadius.circular(8.0),
//                                   child: Image.memory(
//                                     _enrolledFace,
//                                     width: 160,
//                                     height: 160,
//                                   ),
//                                 ),
//                                 const SizedBox(height: 5),
//                                 const Text('Enrolled'),
//                               ],
//                             )
//                             : const SizedBox(height: 1),
//                         _identifiedFace != null
//                             ? Column(
//                               children: [
//                                 ClipRRect(
//                                   borderRadius: BorderRadius.circular(8.0),
//                                   child: Image.memory(
//                                     _identifiedFace,
//                                     width: 160,
//                                     height: 160,
//                                   ),
//                                 ),
//                                 const SizedBox(height: 5),
//                                 const Text('Identified'),
//                               ],
//                             )
//                             : const SizedBox(height: 1),
//                       ],
//                     ),
//                     const SizedBox(height: 10),
//                     Row(
//                       children: [
//                         const SizedBox(width: 16),
//                         Text(
//                           'Identified: $_identifiedName',
//                           style: const TextStyle(fontSize: 18),
//                         ),
//                       ],
//                     ),
//                     const SizedBox(height: 10),
//                     Row(
//                       children: [
//                         const SizedBox(width: 16),
//                         Text(
//                           'Similarity: $_identifiedSimilarity',
//                           style: const TextStyle(fontSize: 18),
//                         ),
//                       ],
//                     ),
//                     const SizedBox(height: 10),
//                     Row(
//                       children: [
//                         const SizedBox(width: 16),
//                         Text(
//                           'Liveness score: $_identifiedLiveness',
//                           style: const TextStyle(fontSize: 18),
//                         ),
//                       ],
//                     ),
//                     const SizedBox(height: 10),
//                     Row(
//                       children: [
//                         const SizedBox(width: 16),
//                         Text(
//                           'Yaw: $_identifiedYaw',
//                           style: const TextStyle(fontSize: 18),
//                         ),
//                       ],
//                     ),
//                     const SizedBox(height: 10),
//                     Row(
//                       children: [
//                         const SizedBox(width: 16),
//                         Text(
//                           'Roll: $_identifiedRoll',
//                           style: const TextStyle(fontSize: 18),
//                         ),
//                       ],
//                     ),
//                     const SizedBox(height: 10),
//                     Row(
//                       children: [
//                         const SizedBox(width: 16),
//                         Text(
//                           'Pitch: $_identifiedPitch',
//                           style: const TextStyle(fontSize: 18),
//                         ),
//                       ],
//                     ),
//                     const SizedBox(height: 16),
//                     ElevatedButton(
//                       style: ElevatedButton.styleFrom(
//                         backgroundColor:
//                             Theme.of(context).colorScheme.primaryContainer,
//                       ),
//                       onPressed: () => faceRecognitionStart(),
//                       child: const Text('Try again'),
//                     ),
//                   ],
//                 ),
//               ),
//             ),
//           ],
//         ),
//       ),
//     );
//   }
// }
//
// class FaceDetectionView extends StatefulWidget
//     implements FaceDetectionInterface {
//   FaceRecognitionViewState faceRecognitionViewState;
//
//   FaceDetectionView({super.key, required this.faceRecognitionViewState});
//
//   @override
//   Future<void> onFaceDetected(faces) async {
//     await faceRecognitionViewState.onFaceDetected(faces);
//   }
//
//   @override
//   State<StatefulWidget> createState() => _FaceDetectionViewState();
// }
//
// class _FaceDetectionViewState extends State<FaceDetectionView> {
//   @override
//   Widget build(BuildContext context) {
//     if (defaultTargetPlatform == TargetPlatform.android) {
//       return AndroidView(
//         viewType: 'facedetectionview',
//         onPlatformViewCreated: _onPlatformViewCreated,
//       );
//     } else {
//       return UiKitView(
//         viewType: 'facedetectionview',
//         onPlatformViewCreated: _onPlatformViewCreated,
//       );
//     }
//   }
//
//   void _onPlatformViewCreated(int id) async {
//     final prefs = await SharedPreferences.getInstance();
//     var cameraLens = prefs.getInt("camera_lens");
//
//     widget
//         .faceRecognitionViewState
//         .faceDetectionViewController = FaceDetectionViewController(id, widget);
//
//     await widget.faceRecognitionViewState.faceDetectionViewController
//         ?.initHandler();
//
//     int? livenessLevel = prefs.getInt("liveness_level");
//     await widget.faceRecognitionViewState._facesdkPlugin.setParam({
//       'check_liveness_level': livenessLevel ?? 0,
//     });
//
//     await widget.faceRecognitionViewState.faceDetectionViewController
//         ?.startCamera(cameraLens ?? 1);
//   }
// }
//
// class FacePainter extends CustomPainter {
//   dynamic faces;
//   double livenessThreshold;
//   FacePainter({required this.faces, required this.livenessThreshold});
//
//   @override
//   void paint(Canvas canvas, Size size) {
//     if (faces != null) {
//       var paint = Paint();
//       paint.color = const Color.fromARGB(0xff, 0xff, 0, 0);
//       paint.style = PaintingStyle.stroke;
//       paint.strokeWidth = 3;
//
//       for (var face in faces) {
//         double xScale = face['frameWidth'] / size.width;
//         double yScale = face['frameHeight'] / size.height;
//
//         String title = "";
//         Color color = const Color.fromARGB(0xff, 0xff, 0, 0);
//         if (face['liveness'] < livenessThreshold) {
//           color = const Color.fromARGB(0xff, 0xff, 0, 0);
//           title = "Spoof" + face['liveness'].toString();
//         } else {
//           color = const Color.fromARGB(0xff, 0, 0xff, 0);
//           title = "Real " + face['liveness'].toString();
//         }
//
//         TextSpan span = TextSpan(
//           style: TextStyle(color: color, fontSize: 20),
//           text: title,
//         );
//         TextPainter tp = TextPainter(
//           text: span,
//           textAlign: TextAlign.left,
//           textDirection: TextDirection.ltr,
//         );
//         tp.layout();
//         tp.paint(canvas, Offset(face['x1'] / xScale, face['y1'] / yScale - 30));
//
//         paint.color = color;
//         canvas.drawRect(
//           Offset(face['x1'] / xScale, face['y1'] / yScale) &
//               Size(
//                 (face['x2'] - face['x1']) / xScale,
//                 (face['y2'] - face['y1']) / yScale,
//               ),
//           paint,
//         );
//       }
//     }
//   }
//
//   @override
//   bool shouldRepaint(CustomPainter oldDelegate) => true;
// }

// import 'dart:async';
// import 'dart:convert';
// import 'package:flutter/foundation.dart';
// import 'package:flutter/material.dart';
// import 'package:flutter/services.dart';
// import 'package:facesdk_plugin/facedetection_interface.dart';
// import 'package:facesdk_plugin/facesdk_plugin.dart';
// import 'package:shared_preferences/shared_preferences.dart';
// import 'package:http/http.dart' as http;
// import '../../model/employee_model.dart';
// import '../../main.dart'; // Import main.dart for MyHomePage
//
// // ignore: must_be_immutable
// class FaceRecognitionView extends StatefulWidget {
//   final Person person;
//   FaceDetectionViewController? faceDetectionViewController;
//
//   FaceRecognitionView({super.key, required this.person});
//
//   @override
//   State<StatefulWidget> createState() => FaceRecognitionViewState();
// }
//
// class FaceRecognitionViewState extends State<FaceRecognitionView> {
//   dynamic _faces;
//   double _livenessThreshold = 0.7;
//   double _identifyThreshold = 0.8;
//   bool _recognized = false;
//   String _statusMessage = "Scanning for face...";
//   String _identifiedSimilarity = "";
//   String _identifiedLiveness = "";
//   var _identifiedFace;
//   var _enrolledFace;
//   final _facesdkPlugin = FacesdkPlugin();
//   FaceDetectionViewController? faceDetectionViewController;
//   Timer? _timeoutTimer;
//   bool _isClockIn = true;
//
//   @override
//   void initState() {
//     super.initState();
//     loadSettings();
//     startFaceRecognition();
//   }
//
//   Future<void> loadSettings() async {
//     final prefs = await SharedPreferences.getInstance();
//     String? livenessThreshold = prefs.getString("liveness_threshold");
//     String? identifyThreshold = prefs.getString("identify_threshold");
//     setState(() {
//       _livenessThreshold = double.parse(livenessThreshold ?? "0.7");
//       _identifyThreshold = double.parse(identifyThreshold ?? "0.8");
//       _isClockIn = prefs.getBool("is_clock_in") ?? true;
//     });
//   }
//
//   Future<void> startFaceRecognition() async {
//     final prefs = await SharedPreferences.getInstance();
//     var cameraLens = prefs.getInt("camera_lens");
//
//     setState(() {
//       _faces = null;
//       _recognized = false;
//       _statusMessage = "Scanning for ${widget.person.name}'s face...";
//     });
//
//     _timeoutTimer = Timer(const Duration(seconds: 20), () async {
//       if (!_recognized && mounted) {
//         setState(() {
//           _statusMessage = "Face not detected. Marking as absent.";
//         });
//         await markAsAbsent();
//         if (mounted) {
//           Navigator.pop(context, false);
//         }
//       }
//     });
//
//     await faceDetectionViewController?.startCamera(cameraLens ?? 1);
//   }
//
//   Future<void> sendClockInRequest() async {
//     try {
//       final response = await http.post(
//         Uri.parse('https://faceapp-api.mindrops.com/api/v1/employees'),
//         headers: {'Content-Type': 'application/json'},
//         body: jsonEncode({
//           'attendance': true,
//           'clockIn': DateTime.now().toUtc().toIso8601String(),
//           'hrId': widget.person.hrId ?? widget.person.name,
//           'name': widget.person.name,
//         }),
//       );
//       if (response.statusCode == 200 || response.statusCode == 201) {
//         print('Clock-in successful for ${widget.person.name}');
//         Navigator.pop(context, true); // Pop with true to notify parent
//         navigateToHomeScreen(); // Then navigate home
//       } else {
//         print('Clock-in failed: ${response.statusCode} - ${response.body}');
//         setState(() {
//           _statusMessage = "Clock-in failed. Please try again.";
//         });
//       }
//     } catch (e) {
//       print('Error sending clock-in request: $e');
//       setState(() {
//         _statusMessage = "Network error. Please try again.";
//       });
//     }
//   }
//
//   Future<void> sendClockOutRequest() async {
//     try {
//       if (widget.person.Id == null || widget.person.Id!.isEmpty) {
//         print('Error: id is null or empty for ${widget.person.name}');
//         setState(() {
//           _statusMessage = "Clock-out failed: Invalid employee ID.";
//         });
//         return;
//       }
//
//       print('Attempting clock-out with id: ${widget.person.Id}');
//       final response = await http.patch(
//         Uri.parse(
//           'https://faceapp-api.mindrops.com/api/v1/employees/${widget.person.Id}',
//         ),
//         headers: {'Content-Type': 'application/json'},
//         body: jsonEncode({
//           'clockOut': DateTime.now().toUtc().toIso8601String(),
//         }),
//       );
//
//       print('Clock-out response: ${response.statusCode} - ${response.body}');
//       if (response.statusCode == 200) {
//         print('Clock-out successful for ${widget.person.name}');
//         Navigator.pop(context, true); // Notify parent (EmployeeClockWidget)
//         navigateToHomeScreen(); // Navigate to HomeScreen
//       } else {
//         print('Clock-out failed: ${response.statusCode} - ${response.body}');
//         setState(() {
//           _statusMessage = "Clock-out failed: ${response.body}";
//         });
//       }
//     } catch (e) {
//       print('Error sending clock-out request: $e');
//       setState(() {
//         _statusMessage = "Network error during clock-out. Please try again.";
//       });
//     }
//   }
//
//   Future<void> markAsAbsent() async {
//     // Assuming absent is handled by clock-in with attendance: false
//     try {
//       final response = await http.post(
//         Uri.parse('https://faceapp-api.mindrops.com/api/v1/employees'),
//         headers: {'Content-Type': 'application/json'},
//         body: jsonEncode({
//           'attendance': false,
//           'clockIn': DateTime.now().toUtc().toIso8601String(),
//           'hrId': widget.person.hrId ?? widget.person.name,
//           'name': widget.person.name,
//         }),
//       );
//       if (response.statusCode == 200 || response.statusCode == 201) {
//         print('Marked as absent for ${widget.person.name}');
//       } else {
//         print('Failed to mark as absent: ${response.statusCode}');
//       }
//     } catch (e) {
//       print('Error marking as absent: $e');
//     }
//   }
//
//   void navigateToHomeScreen() {
//     Navigator.pushAndRemoveUntil(
//       context,
//       MaterialPageRoute(
//         builder: (context) => MyHomePage(title: 'Face Recognition'),
//       ),
//       (route) => false, // Remove all previous routes
//     );
//   }
//
//   Future<bool> onFaceDetected(faces) async {
//     if (_recognized) {
//       return false;
//     }
//
//     if (!mounted) return false;
//
//     setState(() {
//       _faces = faces;
//     });
//
//     bool recognized = false;
//     double similarity = -1;
//     double liveness = -1;
//     var identifiedFace;
//
//     if (faces.isNotEmpty) {
//       var face = faces[0];
//       similarity =
//           await _facesdkPlugin.similarityCalculation(
//             face['templates'],
//             widget.person.templates,
//           ) ??
//           -1;
//       liveness = face['liveness'];
//       identifiedFace = face['faceJpg'];
//
//       if (similarity > _identifyThreshold && liveness > _livenessThreshold) {
//         recognized = true;
//       }
//     }
//
//     if (recognized) {
//       _timeoutTimer?.cancel();
//       setState(() {
//         _recognized = true;
//         _statusMessage = "Recognized ${widget.person.name}!";
//         _identifiedSimilarity = similarity.toStringAsFixed(2);
//         _identifiedLiveness = liveness.toStringAsFixed(2);
//         _enrolledFace = widget.person.faceJpg;
//         _identifiedFace = identifiedFace;
//       });
//
//       if (_isClockIn) {
//         await sendClockInRequest();
//       } else {
//         await sendClockOutRequest();
//       }
//
//       faceDetectionViewController?.stopCamera();
//       setState(() {
//         _faces = null;
//       });
//     }
//
//     return recognized;
//   }
//
//   @override
//   void dispose() {
//     _timeoutTimer?.cancel();
//     faceDetectionViewController?.stopCamera();
//     super.dispose();
//   }
//
//   @override
//   Widget build(BuildContext context) {
//     return WillPopScope(
//       onWillPop: () async {
//         _timeoutTimer?.cancel();
//         faceDetectionViewController?.stopCamera();
//         return true;
//       },
//       child: Scaffold(
//         appBar: AppBar(
//           title: const Text('Face Recognition'),
//           toolbarHeight: 70,
//           centerTitle: true,
//         ),
//         body: Stack(
//           children: <Widget>[
//             FaceDetectionView(faceRecognitionViewState: this),
//             SizedBox(
//               width: double.infinity,
//               height: double.infinity,
//               child: CustomPaint(
//                 painter: FacePainter(
//                   faces: _faces,
//                   livenessThreshold: _livenessThreshold,
//                 ),
//               ),
//             ),
//             Align(
//               alignment: Alignment.topCenter,
//               child: Padding(
//                 padding: const EdgeInsets.all(16.0),
//                 child: Text(
//                   _statusMessage,
//                   style: const TextStyle(
//                     fontSize: 20,
//                     color: Colors.white,
//                     backgroundColor: Colors.black54,
//                   ),
//                 ),
//               ),
//             ),
//             Visibility(
//               visible: _recognized,
//               child: Container(
//                 width: double.infinity,
//                 height: double.infinity,
//                 color: Theme.of(context).colorScheme.background,
//                 child: Column(
//                   mainAxisAlignment: MainAxisAlignment.start,
//                   children: [
//                     const SizedBox(height: 10),
//                     Row(
//                       mainAxisAlignment: MainAxisAlignment.spaceEvenly,
//                       children: <Widget>[
//                         _enrolledFace != null
//                             ? Column(
//                               children: [
//                                 ClipRRect(
//                                   borderRadius: BorderRadius.circular(8.0),
//                                   child: Image.memory(
//                                     _enrolledFace,
//                                     width: 160,
//                                     height: 160,
//                                   ),
//                                 ),
//                                 const SizedBox(height: 5),
//                                 const Text('Enrolled'),
//                               ],
//                             )
//                             : const SizedBox(height: 1),
//                         _identifiedFace != null
//                             ? Column(
//                               children: [
//                                 ClipRRect(
//                                   borderRadius: BorderRadius.circular(8.0),
//                                   child: Image.memory(
//                                     _identifiedFace,
//                                     width: 160,
//                                     height: 160,
//                                   ),
//                                 ),
//                                 const SizedBox(height: 5),
//                                 const Text('Identified'),
//                               ],
//                             )
//                             : const SizedBox(height: 1),
//                       ],
//                     ),
//                     const SizedBox(height: 10),
//                     Text(
//                       'Identified: ${widget.person.name}',
//                       style: const TextStyle(fontSize: 18),
//                     ),
//                     const SizedBox(height: 10),
//                     Text(
//                       'Similarity: $_identifiedSimilarity',
//                       style: const TextStyle(fontSize: 18),
//                     ),
//                     const SizedBox(height: 10),
//                     Text(
//                       'Liveness score: $_identifiedLiveness',
//                       style: const TextStyle(fontSize: 18),
//                     ),
//                     const SizedBox(height: 16),
//                     ElevatedButton(
//                       style: ElevatedButton.styleFrom(
//                         backgroundColor:
//                             Theme.of(context).colorScheme.primaryContainer,
//                       ),
//                       onPressed: startFaceRecognition,
//                       child: const Text('Try again'),
//                     ),
//                   ],
//                 ),
//               ),
//             ),
//           ],
//         ),
//       ),
//     );
//   }
// }
//
// class FaceDetectionView extends StatefulWidget
//     implements FaceDetectionInterface {
//   final FaceRecognitionViewState faceRecognitionViewState;
//
//   const FaceDetectionView({super.key, required this.faceRecognitionViewState});
//
//   @override
//   Future<void> onFaceDetected(faces) async {
//     await faceRecognitionViewState.onFaceDetected(faces);
//   }
//
//   @override
//   State<StatefulWidget> createState() => _FaceDetectionViewState();
// }
//
// class _FaceDetectionViewState extends State<FaceDetectionView> {
//   @override
//   Widget build(BuildContext context) {
//     if (defaultTargetPlatform == TargetPlatform.android) {
//       return AndroidView(
//         viewType: 'facedetectionview',
//         onPlatformViewCreated: _onPlatformViewCreated,
//       );
//     } else {
//       return UiKitView(
//         viewType: 'facedetectionview',
//         onPlatformViewCreated: _onPlatformViewCreated,
//       );
//     }
//   }
//
//   void _onPlatformViewCreated(int id) async {
//     final prefs = await SharedPreferences.getInstance();
//     var cameraLens = prefs.getInt("camera_lens");
//
//     widget
//         .faceRecognitionViewState
//         .faceDetectionViewController = FaceDetectionViewController(id, widget);
//
//     await widget.faceRecognitionViewState.faceDetectionViewController
//         ?.initHandler();
//
//     int? livenessLevel = prefs.getInt("liveness_level");
//     await widget.faceRecognitionViewState._facesdkPlugin.setParam({
//       'check_liveness_level': livenessLevel ?? 0,
//     });
//
//     await widget.faceRecognitionViewState.faceDetectionViewController
//         ?.startCamera(cameraLens ?? 1);
//   }
// }
//
// class FacePainter extends CustomPainter {
//   final dynamic faces;
//   final double livenessThreshold;
//
//   const FacePainter({required this.faces, required this.livenessThreshold});
//
//   @override
//   void paint(Canvas canvas, Size size) {
//     if (faces != null) {
//       var paint =
//           Paint()
//             ..color = const Color.fromARGB(0xff, 0xff, 0, 0)
//             ..style = PaintingStyle.stroke
//             ..strokeWidth = 3;
//
//       for (var face in faces) {
//         double xScale = face['frameWidth'] / size.width;
//         double yScale = face['frameHeight'] / size.height;
//
//         String title = "";
//         Color color = const Color.fromARGB(0xff, 0xff, 0, 0);
//         if (face['liveness'] < livenessThreshold) {
//           color = const Color.fromARGB(0xff, 0xff, 0, 0);
//           title = "Spoof ${face['liveness'].toStringAsFixed(2)}";
//         } else {
//           color = const Color.fromARGB(0xff, 0, 0xff, 0);
//           title = "Real ${face['liveness'].toStringAsFixed(2)}";
//         }
//
//         TextSpan span = TextSpan(
//           style: TextStyle(color: color, fontSize: 20),
//           text: title,
//         );
//         TextPainter tp = TextPainter(
//           text: span,
//           textAlign: TextAlign.left,
//           textDirection: TextDirection.ltr,
//         );
//         tp.layout();
//         tp.paint(canvas, Offset(face['x1'] / xScale, face['y1'] / yScale - 30));
//
//         paint.color = color;
//         canvas.drawRect(
//           Offset(face['x1'] / xScale, face['y1'] / yScale) &
//               Size(
//                 (face['x2'] - face['x1']) / xScale,
//                 (face['y2'] - face['y1']) / yScale,
//               ),
//           paint,
//         );
//       }
//     }
//   }
//
//   @override
//   bool shouldRepaint(CustomPainter oldDelegate) => true;
// }
