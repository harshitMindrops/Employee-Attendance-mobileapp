// import 'dart:typed_data';
// import 'package:flutter/material.dart';
// import 'package:shared_preferences/shared_preferences.dart';
// import '../model/employee_model.dart';
// import '../view/Screen/facedetectionview.dart';
//
// class EmployeeClockWidget extends StatefulWidget {
//   final String employeeName;
//   final Person person;
//   final Uint8List? employeeImage;
//
//   const EmployeeClockWidget({
//     super.key,
//     required this.employeeName,
//     this.employeeImage,
//     required this.person,
//   });
//
//   @override
//   _EmployeeClockWidgetState createState() => _EmployeeClockWidgetState();
// }
//
// class _EmployeeClockWidgetState extends State<EmployeeClockWidget> {
//   bool hasClockedIn = false;
//
//   @override
//   void initState() {
//     super.initState();
//     _loadClockInStatus();
//   }
//
//   // Load the clock-in status from SharedPreferences
//   Future<void> _loadClockInStatus() async {
//     final prefs = await SharedPreferences.getInstance();
//     setState(() {
//       // Use a unique key for each person based on name or hrId
//       hasClockedIn = prefs.getBool('clocked_in_${widget.person.name}') ?? false;
//     });
//   }
//
//   // Save the clock-in status to SharedPreferences
//   Future<void> _saveClockInStatus(bool status) async {
//     final prefs = await SharedPreferences.getInstance();
//     await prefs.setBool('clocked_in_${widget.person.name}', status);
//     setState(() {
//       hasClockedIn = status;
//     });
//   }
//
//   void clockIn() async {
//     final prefs = await SharedPreferences.getInstance();
//     await prefs.setBool("is_clock_in", true);
//     final result = await Navigator.push(
//       context,
//       MaterialPageRoute(
//         builder: (context) => FaceRecognitionView(person: widget.person),
//       ),
//     );
//     if (result == true) {
//       await _saveClockInStatus(true); // Persist the clock-in status
//     }
//   }
//
//   void clockOut() async {
//     final prefs = await SharedPreferences.getInstance();
//     await prefs.setBool("is_clock_in", false);
//     final result = await Navigator.push(
//       context,
//       MaterialPageRoute(
//         builder: (context) => FaceRecognitionView(person: widget.person),
//       ),
//     );
//     if (result == true) {
//       await _saveClockInStatus(false); // Persist the clock-out status
//     }
//   }
//
//   @override
//   Widget build(BuildContext context) {
//     return Card(
//       elevation: 4,
//       margin: const EdgeInsets.all(8),
//       child: Padding(
//         padding: const EdgeInsets.all(12.0),
//         child: Row(
//           mainAxisAlignment: MainAxisAlignment.spaceBetween,
//           crossAxisAlignment: CrossAxisAlignment.center,
//           children: [
//             Row(
//               children: [
//                 widget.employeeImage != null
//                     ? ClipOval(
//                       child: Image.memory(
//                         widget.employeeImage!,
//                         width: 50,
//                         height: 50,
//                         fit: BoxFit.cover,
//                       ),
//                     )
//                     : const Icon(Icons.person, size: 50, color: Colors.grey),
//                 const SizedBox(width: 16),
//                 Text(
//                   widget.employeeName,
//                   style: const TextStyle(
//                     fontSize: 20,
//                     fontWeight: FontWeight.bold,
//                   ),
//                 ),
//               ],
//             ),
//             hasClockedIn
//                 ? ElevatedButton(
//                   onPressed: clockOut,
//                   style: ElevatedButton.styleFrom(
//                     backgroundColor: Colors.white,
//                     foregroundColor: Colors.black,
//                   ),
//                   child: const Text("Clock Out"),
//                 )
//                 : ElevatedButton(
//                   onPressed: clockIn,
//                   style: ElevatedButton.styleFrom(
//                     backgroundColor: Colors.white,
//                     foregroundColor: Colors.black,
//                   ),
//                   child: const Text("Clock In"),
//                 ),
//           ],
//         ),
//       ),
//     );
//   }
// }
