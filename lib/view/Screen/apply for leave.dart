import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:table_calendar/table_calendar.dart';
import '../../service/Leave_Service.dart';

class LeavePage extends StatefulWidget {
  const LeavePage({super.key});

  @override
  State<LeavePage> createState() => _LeavePageState();
}

class _LeavePageState extends State<LeavePage> {
  final LeaveService _leaveService = LeaveService();

  DateTime _focusedDay = DateTime.now();
  DateTime? _rangeStart;
  DateTime? _rangeEnd;
  String _note = '';
  bool _isLoading = false;
  final List<Map<String, dynamic>> _leaveHistory = [];

  int get _leaveDays {
    if (_rangeStart == null) return 0;
    final effectiveEnd = _rangeEnd ?? _rangeStart!;
    return effectiveEnd.difference(_rangeStart!).inDays + 1;
  }

  String _formatDate(DateTime? date) {
    if (date == null) return 'Not selected';
    return DateFormat('dd MMM yyyy').format(date);
  }

  Future<void> _fetchLeaveHistory() async {
    setState(() => _isLoading = true);
    try {
      final response = await _leaveService.getMyLeaves();
      final body = response.data;

      final List<dynamic> leaves =
          (body is Map && body['data'] is List) ? body['data'] : [];

      setState(() {
        _leaveHistory.clear();
        for (var item in leaves) {
          if (item['startDate'] == null || item['endDate'] == null) continue;

          _leaveHistory.add({
            'start': DateTime.parse(item['startDate']),
            'end': DateTime.parse(item['endDate']),
            'status': item['status'] ?? 'Pending',
            'note': item['reason'] ?? '',
          });
        }
      });
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error fetching leaves: $e')));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _submitLeave() async {
    if (_rangeStart == null || _note.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select dates and add a note.')),
      );
      return;
    }
    setState(() => _isLoading = true);
    final effectiveEnd = _rangeEnd ?? _rangeStart!;

    try {
      await _leaveService.applyLeave(
        startDate: DateFormat('yyyy-MM-dd').format(_rangeStart!),
        endDate: DateFormat('yyyy-MM-dd').format(effectiveEnd),
        reason: _note,
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Leave request submitted.')));
      await _fetchLeaveHistory();
      setState(() {
        _rangeStart = null;
        _rangeEnd = null;
        _note = '';
        _focusedDay = DateTime.now();
      });
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error submitting leave: $e')));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _rangeStart = DateTime.now(); // Auto-select current date
    _focusedDay = DateTime.now(); // Set focused day to current date
    _fetchLeaveHistory();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          Container(
            color:
                Theme.of(context).appBarTheme.backgroundColor ??
                const Color(0xFF0A683A),
            child: const TabBar(
              tabs: [Tab(text: 'Apply Leave'), Tab(text: 'Leave History')],
              labelColor: Colors.white,
              unselectedLabelColor: Colors.grey,
              indicatorColor: Colors.white,
            ),
          ),
          Expanded(
            child:
                _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : TabBarView(
                      children: [
                        // Apply Leave Tab
                        Scaffold(
                          body: SingleChildScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(16.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Card(
                                  elevation: 4,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(16.0),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.center,
                                            children: [
                                              const Text(
                                                'Start Date',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              Text(_formatDate(_rangeStart)),
                                            ],
                                          ),
                                        ),
                                        Text(
                                          '$_leaveDays Day',
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.center,
                                            children: [
                                              const Text(
                                                'End Date',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              Text(
                                                _formatDate(
                                                  _rangeEnd ?? _rangeStart,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Container(
                                  decoration: BoxDecoration(
                                    color: Colors.green.shade50,
                                    borderRadius: BorderRadius.circular(12),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.green.shade100,
                                        blurRadius: 4,
                                        offset: Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: TableCalendar(
                                    firstDay: DateTime.utc(2020, 1, 1),
                                    lastDay: DateTime.utc(2030, 12, 31),
                                    focusedDay: _focusedDay,
                                    rangeStartDay: _rangeStart,
                                    rangeEndDay: _rangeEnd,
                                    rangeSelectionMode:
                                        RangeSelectionMode.toggledOn,
                                    onRangeSelected: (start, end, focusedDay) {
                                      setState(() {
                                        _rangeStart = start;
                                        _rangeEnd = end;
                                        _focusedDay = focusedDay;
                                      });
                                    },
                                    onPageChanged: (focusedDay) {
                                      setState(() {
                                        _focusedDay = focusedDay;
                                      });
                                    },
                                    headerStyle: const HeaderStyle(
                                      formatButtonVisible: false,
                                      titleCentered: true,
                                      titleTextStyle: TextStyle(fontSize: 20),
                                    ),
                                    calendarStyle: CalendarStyle(
                                      rangeHighlightColor:
                                          Colors.green.shade300,
                                      markerDecoration: const BoxDecoration(
                                        color: Color(0xFF0A683A),
                                        shape: BoxShape.circle,
                                      ),
                                      todayDecoration: BoxDecoration(
                                        color: Colors.green.shade400,
                                        shape: BoxShape.circle,
                                      ),
                                      selectedDecoration: BoxDecoration(
                                        color: Colors.green.shade700,
                                        shape: BoxShape.circle,
                                      ),
                                      defaultTextStyle: const TextStyle(
                                        color: Colors.black,
                                      ),
                                      weekendTextStyle: const TextStyle(
                                        color: Colors.black,
                                      ),
                                    ),
                                    daysOfWeekStyle: const DaysOfWeekStyle(
                                      weekdayStyle: TextStyle(
                                        color: Colors.black,
                                      ),
                                      weekendStyle: TextStyle(
                                        color: Colors.black,
                                      ),
                                    ),
                                    availableGestures: AvailableGestures.all,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                const Text(
                                  'Note to the Approver (Required)',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                                TextField(
                                  maxLines: 5,
                                  decoration: InputDecoration(
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    hintText: 'Enter your reason for leave...',
                                  ),
                                  onChanged: (value) => _note = value,
                                ),
                                const SizedBox(height: 8),
                                const SizedBox(height: 16),
                                ElevatedButton.icon(
                                  onPressed: _submitLeave,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF0A683A),
                                    foregroundColor: Colors.white,
                                    minimumSize: const Size.fromHeight(48),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  icon: const Icon(Icons.send),
                                  label: Text(
                                    'Request Leave for $_leaveDays ${_leaveDays == 1 ? 'Day' : 'Days'}',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        // Leave History Tab
                        _leaveHistory.isEmpty
                            ? const Center(
                              child: Text(
                                'No leave history',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.grey,
                                ),
                              ),
                            )
                            : ListView.builder(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.all(16.0),
                              itemCount: _leaveHistory.length,
                              itemBuilder: (context, index) {
                                final startDate =
                                    _leaveHistory[index]['start'] as DateTime;
                                final endDate =
                                    _leaveHistory[index]['end'] as DateTime;

                                final formattedStart = _formatDate(startDate);
                                final formattedEnd = _formatDate(endDate);

                                final days =
                                    endDate.difference(startDate).inDays + 1;
                                final dateText =
                                    formattedStart == formattedEnd
                                        ? formattedStart
                                        : '$formattedStart to $formattedEnd';

                                Color statusColor;
                                Color backgroundColor;
                                switch (_leaveHistory[index]['status']) {
                                  case 'APPROVED':
                                    statusColor = Colors.green;
                                    backgroundColor = Colors.green.shade100;
                                    break;
                                  case 'PENDING':
                                    statusColor = Colors.orange;
                                    backgroundColor = Colors.orange.shade100;
                                    break;
                                  case 'REJECTED':
                                    statusColor = Colors.red;
                                    backgroundColor = Colors.red.shade100;
                                    break;
                                  default:
                                    statusColor = Colors.red;
                                    backgroundColor = Colors.red.shade100;
                                    break;
                                }

                                return Card(
                                  elevation: 2,
                                  margin: const EdgeInsets.only(bottom: 16),
                                  child: ListTile(
                                    title: Text(dateText),
                                    subtitle: Text(
                                      '$days day${days > 1 ? 's' : ''}',
                                    ),
                                    trailing: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: backgroundColor,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        _leaveHistory[index]['status'],
                                        style: TextStyle(
                                          color: statusColor,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                      ],
                    ),
          ),
        ],
      ),
    );
  }
}
