import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Error fetching leaves: $e',
            style: GoogleFonts.poppins(fontSize: 13),
          ),
          backgroundColor: const Color(0xFFD32F2F),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _submitLeave() async {
    if (_rangeStart == null || _note.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Please select leave dates and enter a reason.',
            style: GoogleFonts.poppins(fontSize: 13),
          ),
          backgroundColor: const Color(0xFFD32F2F),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
      return;
    }
    setState(() => _isLoading = true);
    final effectiveEnd = _rangeEnd ?? _rangeStart!;

    try {
      await _leaveService.applyLeave(
        startDate: DateFormat('yyyy-MM-dd').format(_rangeStart!),
        endDate: DateFormat('yyyy-MM-dd').format(effectiveEnd),
        reason: _note.trim(),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Leave request submitted successfully!',
            style: GoogleFonts.poppins(fontSize: 13),
          ),
          backgroundColor: const Color(0xFF5097C9),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
      await _fetchLeaveHistory();
      if (mounted) {
        setState(() {
          _rangeStart = null;
          _rangeEnd = null;
          _note = '';
          _focusedDay = DateTime.now();
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Error submitting leave: $e',
              style: GoogleFonts.poppins(fontSize: 13),
            ),
            backgroundColor: const Color(0xFFD32F2F),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _rangeStart = DateTime.now();
    _focusedDay = DateTime.now();
    _fetchLeaveHistory();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: const Color(0xFFF4F8FB),
        body: SafeArea(
          child: Column(
            children: [
              // Styled Tab Bar Container
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Container(
                  height: 48,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8F2EC),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: TabBar(
                    indicator: BoxDecoration(
                      color: const Color(0xFF5097C9),
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF5097C9).withValues(alpha: 0.25),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: Colors.transparent,
                    labelColor: Colors.white,
                    unselectedLabelColor: const Color(0xFF6B7F74),
                    labelStyle: GoogleFonts.poppins(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                    unselectedLabelStyle: GoogleFonts.poppins(
                      fontWeight: FontWeight.w500,
                      fontSize: 13,
                    ),
                    tabs: const [
                      Tab(text: 'Apply Leave'),
                      Tab(text: 'Leave History'),
                    ],
                  ),
                ),
              ),

              Expanded(
                child: _isLoading
                    ? const Center(
                        child: CircularProgressIndicator(color: Color(0xFF5097C9)),
                      )
                    : TabBarView(
                        children: [
                          // Tab 1: Apply Leave
                          SingleChildScrollView(
                            padding: const EdgeInsets.all(16.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Date Range Summary Card
                                Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(18),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(alpha: 0.04),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Start Date',
                                              style: GoogleFonts.poppins(
                                                fontSize: 11,
                                                color: const Color(0xFF8A9E93),
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              _formatDate(_rangeStart),
                                              style: GoogleFonts.poppins(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                                color: const Color(0xFF182D3B),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFE5F1FA),
                                          borderRadius: BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          '$_leaveDays ${_leaveDays == 1 ? 'Day' : 'Days'}',
                                          style: GoogleFonts.poppins(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: const Color(0xFF5097C9),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.end,
                                          children: [
                                            Text(
                                              'End Date',
                                              style: GoogleFonts.poppins(
                                                fontSize: 11,
                                                color: const Color(0xFF8A9E93),
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              _formatDate(_rangeEnd ?? _rangeStart),
                                              style: GoogleFonts.poppins(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                                color: const Color(0xFF182D3B),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),

                                const SizedBox(height: 16),

                                // Calendar Card
                                Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(18),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(alpha: 0.04),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  child: TableCalendar(
                                    firstDay: DateTime.utc(2020, 1, 1),
                                    lastDay: DateTime.utc(2030, 12, 31),
                                    focusedDay: _focusedDay,
                                    rangeStartDay: _rangeStart,
                                    rangeEndDay: _rangeEnd,
                                    rangeSelectionMode: RangeSelectionMode.toggledOn,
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
                                    headerStyle: HeaderStyle(
                                      formatButtonVisible: false,
                                      titleCentered: true,
                                      titleTextStyle: GoogleFonts.poppins(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                        color: const Color(0xFF182D3B),
                                      ),
                                      leftChevronIcon: const Icon(
                                        Icons.chevron_left_rounded,
                                        color: Color(0xFF5097C9),
                                      ),
                                      rightChevronIcon: const Icon(
                                        Icons.chevron_right_rounded,
                                        color: Color(0xFF5097C9),
                                      ),
                                    ),
                                    calendarStyle: CalendarStyle(
                                      rangeHighlightColor:
                                          const Color(0xFF5097C9).withValues(alpha: 0.15),
                                      selectedDecoration: const BoxDecoration(
                                        color: Color(0xFF5097C9),
                                        shape: BoxShape.circle,
                                      ),
                                      rangeStartDecoration: const BoxDecoration(
                                        color: Color(0xFF5097C9),
                                        shape: BoxShape.circle,
                                      ),
                                      rangeEndDecoration: const BoxDecoration(
                                        color: Color(0xFF5097C9),
                                        shape: BoxShape.circle,
                                      ),
                                      todayDecoration: BoxDecoration(
                                        color: const Color(0xFF5097C9).withValues(alpha: 0.3),
                                        shape: BoxShape.circle,
                                      ),
                                      defaultTextStyle: GoogleFonts.poppins(
                                        fontSize: 13,
                                        color: const Color(0xFF182D3B),
                                      ),
                                      weekendTextStyle: GoogleFonts.poppins(
                                        fontSize: 13,
                                        color: Colors.red.shade400,
                                      ),
                                    ),
                                  ),
                                ),

                                const SizedBox(height: 16),

                                // Reason Note
                                Text(
                                  'Reason for Leave',
                                  style: GoogleFonts.poppins(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: const Color(0xFF324B3E),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextField(
                                  maxLines: 3,
                                  style: GoogleFonts.poppins(fontSize: 14),
                                  decoration: InputDecoration(
                                    filled: true,
                                    fillColor: Colors.white,
                                    hintText: 'Enter reason for taking leave...',
                                    hintStyle: GoogleFonts.poppins(
                                      fontSize: 13,
                                      color: const Color(0xFF9EAEA5),
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      borderSide: const BorderSide(
                                        color: Color(0xFFDDECE3),
                                        width: 1.2,
                                      ),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      borderSide: const BorderSide(
                                        color: Color(0xFFDDECE3),
                                        width: 1.2,
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      borderSide: const BorderSide(
                                        color: Color(0xFF5097C9),
                                        width: 1.8,
                                      ),
                                    ),
                                  ),
                                  onChanged: (value) => _note = value,
                                ),

                                const SizedBox(height: 20),

                                // Submit Button
                                SizedBox(
                                  width: double.infinity,
                                  height: 52,
                                  child: ElevatedButton.icon(
                                    onPressed: _submitLeave,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF5097C9),
                                      foregroundColor: Colors.white,
                                      elevation: 2,
                                      shadowColor:
                                          const Color(0xFF5097C9).withValues(alpha: 0.4),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                    ),
                                    icon: const Icon(Icons.send_rounded, size: 18),
                                    label: Text(
                                      'Request Leave for $_leaveDays ${_leaveDays == 1 ? 'Day' : 'Days'}',
                                      style: GoogleFonts.poppins(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Tab 2: Leave History
                          _leaveHistory.isEmpty
                              ? Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Container(
                                        width: 76,
                                        height: 76,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: const Color(0xFF5097C9).withValues(alpha: 0.08),
                                        ),
                                        child: const Icon(
                                          Icons.event_busy_rounded,
                                          size: 38,
                                          color: Color(0xFF5097C9),
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        'No Leave History',
                                        style: GoogleFonts.poppins(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w700,
                                          color: const Color(0xFF182D3B),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Your submitted leaves will appear here.',
                                        style: GoogleFonts.poppins(
                                          fontSize: 13,
                                          color: const Color(0xFF6B7F74),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : ListView.builder(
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
                                    final dateText = formattedStart == formattedEnd
                                        ? formattedStart
                                        : '$formattedStart → $formattedEnd';

                                    Color statusColor;
                                    Color bgColor;
                                    String status = (_leaveHistory[index]['status'] ?? 'PENDING')
                                        .toString()
                                        .toUpperCase();

                                    switch (status) {
                                      case 'APPROVED':
                                        statusColor = const Color(0xFF3F85B5);
                                        bgColor = const Color(0xFFE5F1FA);
                                        break;
                                      case 'PENDING':
                                        statusColor = const Color(0xFFE65100);
                                        bgColor = const Color(0xFFFFF3E0);
                                        break;
                                      case 'REJECTED':
                                        statusColor = const Color(0xFFC62828);
                                        bgColor = const Color(0xFFFFEBEE);
                                        break;
                                      default:
                                        statusColor = const Color(0xFFE65100);
                                        bgColor = const Color(0xFFFFF3E0);
                                        break;
                                    }

                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 12),
                                      padding: const EdgeInsets.all(16),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(16),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(alpha: 0.03),
                                            blurRadius: 10,
                                            offset: const Offset(0, 4),
                                          ),
                                        ],
                                        border: Border.all(
                                          color: const Color(0xFFE8F2EC),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 44,
                                            height: 44,
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFE5F1FA),
                                              borderRadius: BorderRadius.circular(12),
                                            ),
                                            child: const Icon(
                                              Icons.calendar_month_rounded,
                                              color: Color(0xFF5097C9),
                                              size: 22,
                                            ),
                                          ),
                                          const SizedBox(width: 14),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  dateText,
                                                  style: GoogleFonts.poppins(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 14,
                                                    color: const Color(0xFF182D3B),
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  '$days ${days == 1 ? 'day' : 'days'} • ${_leaveHistory[index]['note'] ?? ''}',
                                                  style: GoogleFonts.poppins(
                                                    fontSize: 12,
                                                    color: const Color(0xFF6B7F74),
                                                  ),
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ],
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: bgColor,
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              status,
                                              style: GoogleFonts.poppins(
                                                color: statusColor,
                                                fontWeight: FontWeight.w600,
                                                fontSize: 11,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
