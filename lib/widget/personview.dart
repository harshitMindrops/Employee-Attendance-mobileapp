// import 'package:flutter/material.dart';
// import '../main.dart';
// import '../model/employee_model.dart';
// import '../view/Screen/Homepage.dart';
// import 'Employees_clockin_widget.dart';
//
// // ignore: must_be_immutable
//
// class PersonView extends StatefulWidget {
//   final List<EmployeeModel> personList;
//   final MyHomePageState homePageState;
//
//   const PersonView({
//     super.key,
//     required this.personList,
//     required this.homePageState,
//   });
//
//   @override
//   _PersonViewState createState() => _PersonViewState();
// }
//
// class _PersonViewState extends State<PersonView> {
//   Future<void> deletePerson(int index) async {
//     await widget.homePageState.deletePerson(index);
//   }
//
//   @override
//   Widget build(BuildContext context) {
//     return ListView.builder(
//       itemCount: widget.personList.length,
//       itemBuilder: (BuildContext context, int index) {
//         return Padding(
//           padding: const EdgeInsets.symmetric(
//             vertical: 8.0,
//             horizontal: 16.0,
//           ), // Optional padding
//           child: Row(
//             crossAxisAlignment:
//                 CrossAxisAlignment.center, // Align items vertically centered
//             children: [
//               ClipRRect(
//                 borderRadius: BorderRadius.circular(28.0),
//                 child: Image.memory(
//                   widget.personList[index].faceJpg,
//                   width: 56,
//                   height: 56,
//                 ),
//               ),
//               const SizedBox(width: 16),
//               Text(widget.personList[index].name),
//               // EmployeeClockWidget takes most of the available width
//               // Expanded(
//               //   child: EmployeeClockWidget(
//               //     employeeName: widget.personList[index].name,
//               //     person: widget.personList[index],
//               //     employeeImage: widget.personList[index].faceJpg,
//               //   ),
//               // ),
//               // Delete button with fixed width
//               // IconButton(
//               //   icon: const Icon(Icons.delete, color: Colors.red),
//               //   onPressed: () => deletePerson(index),
//               //   padding: const EdgeInsets.all(8.0), // Adjust padding if needed
//               //   constraints:
//               //       const BoxConstraints(), // Remove default min width/height
//               // ),
//             ],
//           ),
//         );
//       },
//     );
//   }
// }
//
// //Card(
// //             child: Row(
// //               children: [
// //                 const SizedBox(width: 16),
// //                 ClipRRect(
// //                   borderRadius: BorderRadius.circular(28.0),
// //                   child: Image.memory(
// //                     widget.personList[index].faceJpg,
// //                     width: 56,
// //                     height: 56,
// //                   ),
// //                 ),
// //                 const SizedBox(width: 16),
// //                 Text(widget.personList[index].name),
// //                 const Spacer(),
// //                 IconButton(
// //                   icon: const Icon(Icons.delete),
// //                   onPressed: () => deletePerson(index),
// //                 ),
// //                 const SizedBox(width: 8),
// //               ],
// //             ),
// //           ),
