import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:open_file/open_file.dart';
import 'session_page.dart';

class TeacherHomePage extends StatefulWidget {
  const TeacherHomePage({Key? key}) : super(key: key);

  @override
  State<TeacherHomePage> createState() => _TeacherHomePageState();
}

class _TeacherHomePageState extends State<TeacherHomePage> with SingleTickerProviderStateMixin {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final _secureStorage = const FlutterSecureStorage();

  Map<String, dynamic>? _teacherData;
  bool _isLoading = true;
  int _currentIndex = 0;
  List<Map<String, dynamic>> _students = [];
  DateTime _selectedDate = DateTime.now();
  List<Map<String, dynamic>> _previousClasses = [];
  bool _loadingPreviousClasses = false;
  late AnimationController _animationController;

  @override
  void initState() {
    super.initState();
    _loadTeacherData();

    _animationController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  Future<void> _loadTeacherData() async {
    setState(() {
      _isLoading = true;
    });

    try {
      final user = _auth.currentUser;
      if (user == null) {
        _navigateToLogin();
        return;
      }

      final teacherDoc = await _firestore
          .collection('teachers')
          .where('email', isEqualTo: user.email)
          .limit(1)
          .get();

      if (teacherDoc.docs.isEmpty) {
        _navigateToLogin();
        return;
      }

      setState(() {
        _teacherData = teacherDoc.docs.first.data();
      });

      await _loadStudents();

      setState(() {
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _isLoading = false;
      });
      _showErrorDialog('Error loading data: ${e.toString()}');
    }
  }

  Future<void> _loadStudents() async {
    try {
      final studentsSnapshot = await _firestore.collection('students').get();
      setState(() {
        _students = studentsSnapshot.docs
            .map((doc) => {'id': doc.id, ...doc.data()})
            .toList();
      });
    } catch (e) {
      _showErrorDialog('Error loading students: ${e.toString()}');
    }
  }

  Future<void> _loadPreviousAttendance(DateTime date) async {
    setState(() {
      _loadingPreviousClasses = true;
      _previousClasses = [];
    });

    try {
      final String dayName = DateFormat('EEEE').format(date);

      if (_teacherData == null || _teacherData!['name'] == null) {
        setState(() {
          _loadingPreviousClasses = false;
        });
        return;
      }

      final teacherName = _teacherData!['name'];
      final teacherId = _teacherData!['teacher_id'];

      final classesSnapshot = await _firestore.collection('classes').get();

      List<Map<String, dynamic>> matchingClasses = [];

      for (var doc in classesSnapshot.docs) {
        final classData = doc.data();
        final List<dynamic> timetable = classData['timetable'] ?? [];

        for (var entry in timetable) {
          final Map<String, dynamic> mapEntry = Map<String, dynamic>.from(entry);

          if ((mapEntry['teacher'] == teacherName || mapEntry['teacher_id'] == teacherId)
              && mapEntry['day'] == dayName) {
            mapEntry['className'] = classData['name'];
            mapEntry['classId'] = doc.id;
            matchingClasses.add(mapEntry);
          }
        }
      }

      final formattedDate = DateFormat('yyyy-M-d').format(date);

      for (var classInfo in matchingClasses) {
        final attendanceSnapshot = await _firestore
            .collection('attendance')
            .where('className', isEqualTo: classInfo['className'])
            .where('date', isEqualTo: formattedDate)
            .where('subject', isEqualTo: classInfo['subject'])
            .get();

        if (attendanceSnapshot.docs.isNotEmpty) {
          final attendanceData = attendanceSnapshot.docs.first.data();
          final List<dynamic> presentStudentIds = attendanceData['presentStudentIds'] ?? [];

          classInfo['attendanceId'] = attendanceSnapshot.docs.first.id;
          classInfo['presentCount'] = presentStudentIds.length;
          classInfo['totalCount'] = _students.length;
          classInfo['hasAttendance'] = true;
        } else {
          classInfo['hasAttendance'] = false;
        }

        _previousClasses.add(classInfo);
      }

      final universalSessionsSnapshot = await _firestore
          .collection('universal_sessions')
          .where('created_by', isEqualTo: teacherId)
          .where('date', isEqualTo: formattedDate)
          .get();

      for (var doc in universalSessionsSnapshot.docs) {
        final sessionData = doc.data();

        final universalSession = {
          'className': 'Universal Session',
          'subject': sessionData['name'],
          'fromTime': sessionData['start_time'],
          'toTime': sessionData['end_time'],
          'day': dayName,
          'venue': sessionData['venue'],
          'isUniversal': true,
          'id': doc.id,
        };

        final attendanceSnapshot = await _firestore
            .collection('universal_attendance')
            .where('session_id', isEqualTo: doc.id)
            .limit(1)
            .get();

        if (attendanceSnapshot.docs.isNotEmpty) {
          final attendanceData = attendanceSnapshot.docs.first.data();
          final Map<String, dynamic> attendanceMap = Map<String, dynamic>.from(attendanceData['attendance'] ?? {});

          int presentCount = 0;
          attendanceMap.forEach((key, value) {
            if (value == true) presentCount++;
          });

          universalSession['attendanceId'] = attendanceSnapshot.docs.first.id;
          universalSession['presentCount'] = presentCount;
          universalSession['totalCount'] = attendanceMap.length;
          universalSession['hasAttendance'] = true;
        } else {
          universalSession['hasAttendance'] = false;
        }

        _previousClasses.add(universalSession);
      }

      setState(() {
        _loadingPreviousClasses = false;
      });
    } catch (e) {
      setState(() {
        _loadingPreviousClasses = false;
      });
      _showErrorDialog('Error loading previous attendance: ${e.toString()}');
    }
  }

  Future<void> _generateAttendanceReport(Map<String, dynamic> classInfo) async {
    try {
      if (!classInfo['hasAttendance']) {
        _showErrorDialog('No attendance data available for this class.');
        return;
      }

      final bool isUniversal = classInfo['isUniversal'] ?? false;
      late Map<String, dynamic> attendanceData;
      late List<Map<String, dynamic>> studentsWithAttendance = [];

      if (isUniversal) {
        final attendanceDoc = await _firestore
            .collection('universal_attendance')
            .doc(classInfo['attendanceId'])
            .get();

        if (!attendanceDoc.exists) {
          _showErrorDialog('Attendance data not found.');
          return;
        }

        attendanceData = attendanceDoc.data()!;
        final Map<String, dynamic> attendanceMap = Map<String, dynamic>.from(attendanceData['attendance'] ?? {});

        for (var studentId in attendanceMap.keys) {
          final studentDoc = await _firestore
              .collection('students')
              .where('student_id', isEqualTo: studentId)
              .limit(1)
              .get();

          if (studentDoc.docs.isNotEmpty) {
            final studentData = studentDoc.docs.first.data();
            studentsWithAttendance.add({
              'id': studentId,
              'name': studentData['name'] ?? 'Unknown',
              'present': attendanceMap[studentId] ?? false,
            });
          } else {
            studentsWithAttendance.add({
              'id': studentId,
              'name': 'Unknown Student',
              'present': attendanceMap[studentId] ?? false,
            });
          }
        }
      } else {
        final attendanceDoc = await _firestore
            .collection('attendance')
            .doc(classInfo['attendanceId'])
            .get();

        if (!attendanceDoc.exists) {
          _showErrorDialog('Attendance data not found.');
          return;
        }

        attendanceData = attendanceDoc.data()!;
        final List<dynamic> presentStudentIds = attendanceData['presentStudentIds'] ?? [];

        final classStudents = _students.where((student) {
          return student['class'] == classInfo['className'];
        }).toList();

        for (var student in classStudents) {
          final studentId = student['student_id'];
          final bool isPresent = presentStudentIds.contains(studentId);

          studentsWithAttendance.add({
            'id': studentId,
            'name': student['name'] ?? 'Unknown',
            'present': isPresent,
          });
        }
      }

      studentsWithAttendance.sort((a, b) => a['name'].compareTo(b['name']));

      final pdf = pw.Document();

      pdf.addPage(
        pw.Page(
          build: (pw.Context context) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Center(
                  child: pw.Text(
                    'Attendance Report',
                    style: pw.TextStyle(
                      fontSize: 24,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
                pw.SizedBox(height: 20),
                pw.Text('Class: ${classInfo['className']}', style: pw.TextStyle(fontSize: 16)),
                pw.Text('Subject: ${classInfo['subject']}', style: pw.TextStyle(fontSize: 16)),
                pw.Text('Date: ${DateFormat('yyyy-MM-dd').format(_selectedDate)}', style: pw.TextStyle(fontSize: 16)),
                pw.Text('Teacher: ${_teacherData!['name']}', style: pw.TextStyle(fontSize: 16)),
                pw.SizedBox(height: 20),
                pw.Text(
                  'Attendance Summary: ${classInfo['presentCount']} present out of ${classInfo['totalCount']} students (${classInfo['totalCount'] > 0 ? ((classInfo['presentCount'] / classInfo['totalCount']) * 100).toStringAsFixed(2) : 0}%)',
                  style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
                ),
                pw.SizedBox(height: 20),
                pw.Table(
                  border: pw.TableBorder.all(),
                  columnWidths: {
                    0: pw.FractionColumnWidth(0.1),
                    1: pw.FractionColumnWidth(0.3),
                    2: pw.FractionColumnWidth(0.4),
                    3: pw.FractionColumnWidth(0.2),
                  },
                  children: [
                    pw.TableRow(
                      decoration: pw.BoxDecoration(color: PdfColors.grey300),
                      children: [
                        pw.Padding(
                          padding: pw.EdgeInsets.all(8),
                          child: pw.Text('No.', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                        ),
                        pw.Padding(
                          padding: pw.EdgeInsets.all(8),
                          child: pw.Text('Student ID', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                        ),
                        pw.Padding(
                          padding: pw.EdgeInsets.all(8),
                          child: pw.Text('Name', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                        ),
                        pw.Padding(
                          padding: pw.EdgeInsets.all(8),
                          child: pw.Text('Status', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                        ),
                      ],
                    ),
                    ...studentsWithAttendance.asMap().entries.map((entry) {
                      final index = entry.key;
                      final student = entry.value;
                      return pw.TableRow(
                        children: [
                          pw.Padding(
                            padding: pw.EdgeInsets.all(8),
                            child: pw.Text('${index + 1}'),
                          ),
                          pw.Padding(
                            padding: pw.EdgeInsets.all(8),
                            child: pw.Text(student['id']),
                          ),
                          pw.Padding(
                            padding: pw.EdgeInsets.all(8),
                            child: pw.Text(student['name']),
                          ),
                          pw.Padding(
                            padding: pw.EdgeInsets.all(8),
                            child: pw.Text(
                              student['present'] ? 'Present' : 'Absent',
                              style: pw.TextStyle(
                                color: student['present'] ? PdfColors.green : PdfColors.red,
                                fontWeight: pw.FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      );
                    }).toList(),
                  ],
                ),
                pw.SizedBox(height: 40),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Generated on: ${DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now())}'),
                    pw.Text('Teacher Signature: ________________'),
                  ],
                ),
              ],
            );
          },
        ),
      );

      final output = await getTemporaryDirectory();
      final file = File(
        '${output.path}/attendance_${classInfo['className']}_${DateFormat('yyyy-MM-dd').format(_selectedDate)}.pdf',
      );
      await file.writeAsBytes(await pdf.save());

      OpenFile.open(file.path);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Attendance report saved to: ${file.path}')),
      );
    } catch (e) {
      _showErrorDialog('Error generating report: ${e.toString()}');
    }
  }

  void _navigateToLogin() {
    Navigator.pushReplacementNamed(context, '/teacher_login');
  }

  void _showErrorDialog(String message) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Error'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _signOut() async {
    if (_teacherData != null && _teacherData!['teacher_id'] != null) {
      try {
        await _firestore
            .collection('teachers')
            .doc(_teacherData!['teacher_id'])
            .update({'last_logout': FieldValue.serverTimestamp()});
      } catch (e) {
        debugPrint('Error updating logout timestamp: $e');
      }
    }
    await FirebaseAuth.instance.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('is_logged_in_teacher');
    await prefs.remove('teacher_id');
    await _secureStorage.delete(key: 'teacher_id');
    if (!mounted) return;
    Navigator.pushReplacementNamed(context, '/');
  }

  void _showCreateUniversalSessionDialog() {
    final TextEditingController sessionNameController = TextEditingController();
    final TextEditingController venueController = TextEditingController();
    DateTime selectedDate = DateTime.now();
    TimeOfDay startTime = TimeOfDay.now();
    TimeOfDay endTime = TimeOfDay(
      hour: TimeOfDay.now().hour + 1,
      minute: TimeOfDay.now().minute,
    );

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: const Text('Create Universal Session'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: sessionNameController,
                    decoration: const InputDecoration(
                      labelText: 'Session Name/Subject',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: venueController,
                    decoration: const InputDecoration(
                      labelText: 'Venue',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Text('Date: ', style: TextStyle(fontWeight: FontWeight.bold)),
                      TextButton.icon(
                        icon: const Icon(Icons.calendar_today),
                        label: Text(DateFormat('yyyy-MM-dd').format(selectedDate)),
                        onPressed: () async {
                          final DateTime? picked = await showDatePicker(
                            context: context,
                            initialDate: selectedDate,
                            firstDate: DateTime.now(),
                            lastDate: DateTime.now().add(const Duration(days: 365)),
                          );
                          if (picked != null) {
                            setState(() {
                              selectedDate = picked;
                            });
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Text('Start Time: ', style: TextStyle(fontWeight: FontWeight.bold)),
                      TextButton.icon(
                        icon: const Icon(Icons.access_time),
                        label: Text(startTime.format(context)),
                        onPressed: () async {
                          final TimeOfDay? picked = await showTimePicker(
                            context: context,
                            initialTime: startTime,
                          );
                          if (picked != null) {
                            setState(() {
                              startTime = picked;
                              if (endTime.hour < startTime.hour ||
                                  (endTime.hour == startTime.hour && endTime.minute < startTime.minute)) {
                                endTime = TimeOfDay(
                                  hour: startTime.hour + 1,
                                  minute: startTime.minute,
                                );
                              }
                            });
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Text('End Time: ', style: TextStyle(fontWeight: FontWeight.bold)),
                      TextButton.icon(
                        icon: const Icon(Icons.access_time),
                        label: Text(endTime.format(context)),
                        onPressed: () async {
                          final TimeOfDay? picked = await showTimePicker(
                            context: context,
                            initialTime: endTime,
                          );
                          if (picked != null) {
                            setState(() {
                              endTime = picked;
                            });
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () async {
                  if (sessionNameController.text.isEmpty || venueController.text.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Please fill all fields')),
                    );
                    return;
                  }

                  try {
                    final universalSessionData = {
                      'name': sessionNameController.text,
                      'venue': venueController.text,
                      'date': DateFormat('yyyy-MM-dd').format(selectedDate),
                      'start_time': startTime.format(context),
                      'end_time': endTime.format(context),
                      'created_by': _teacherData!['teacher_id'],
                      'teacher_name': _teacherData!['name'],
                      'type': 'universal',
                      'created_at': FieldValue.serverTimestamp(),
                    };

                    final docRef = await _firestore
                        .collection('universal_sessions')
                        .add(universalSessionData);

                    if (!mounted) return;
                    Navigator.pop(context);

                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => SessionPage(
                          sessionData: {
                            'id': docRef.id,
                            'subject': sessionNameController.text,
                            'venue': venueController.text,
                            'date': DateFormat('yyyy-MM-dd').format(selectedDate),
                            'fromTime': startTime.format(context),
                            'toTime': endTime.format(context),
                            'isUniversal': true,
                          },
                        ),
                      ),
                    );
                  } catch (e) {
                    _showErrorDialog('Error creating session: ${e.toString()}');
                  }
                },
                child: const Text('Create Session'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildProfilePage() {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    if (_teacherData == null) return const Center(child: Text('No teacher data found'));

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 800),
            curve: Curves.easeOutBack,
            builder: (context, value, child) {
              return Transform.scale(
                scale: value,
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        const Color(0xFF3F51B5).withOpacity(0.8),
                        const Color(0xFF5C6BC0).withOpacity(0.9),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.1),
                        blurRadius: 10,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 50,
                        backgroundColor: Colors.white,
                        child: Text(
                          _teacherData!['name'][0].toUpperCase(),
                          style: const TextStyle(fontSize: 36, color: Color(0xFF3F51B5), fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _teacherData!['name'],
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      Text(
                        'Teacher ID: ${_teacherData!['teacher_id']}',
                        style: TextStyle(color: Colors.white.withOpacity(0.9), fontSize: 16),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

          const SizedBox(height: 24),

          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 800),
            curve: Curves.easeOutQuart,
            builder: (context, value, child) {
              return Transform.translate(
                offset: Offset(0, 50 * (1 - value)),
                child: Opacity(
                  opacity: value,
                  child: Row(
                    children: [
                      _buildStatCard(
                        title: 'Assigned Classes',
                        value: (_teacherData!['assigned_classes'] as List?)?.length.toString() ?? '0',
                        icon: Icons.class_,
                        color: Colors.green,
                      ),
                      const SizedBox(width: 16),
                      _buildStatCard(
                        title: 'Today\'s Classes',
                        value: '3',
                        icon: Icons.today,
                        color: Colors.orange,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

          const SizedBox(height: 24),

          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 800),
            curve: Curves.easeOutQuart,
            builder: (context, value, child) {
              return Transform.translate(
                offset: Offset(0, 50 * (1 - value)),
                child: Opacity(
                  opacity: value,
                  child: _buildInfoCard('Teacher Information', [
                    _buildInfoRow('Email', _teacherData!['email']),
                    if (_teacherData!['device_id'] != null)
                      _buildInfoRow('Device ID', _teacherData!['device_id']),
                    if (_teacherData!['last_login'] != null)
                      _buildInfoRow('Last Login', DateFormat('yyyy-MM-dd HH:mm').format(_teacherData!['last_login'].toDate())),
                  ]),
                ),
              );
            },
          ),

          const SizedBox(height: 24),

          if (_teacherData!['assigned_classes'] != null && (_teacherData!['assigned_classes'] as List).isNotEmpty)
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.0, end: 1.0),
              duration: const Duration(milliseconds: 800),
              curve: Curves.easeOutQuart,
              builder: (context, value, child) {
                return Transform.translate(
                  offset: Offset(0, 50 * (1 - value)),
                  child: Opacity(
                    opacity: value,
                    child: Card(
                      elevation: 4,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.school, color: Color(0xFF3F51B5)),
                                SizedBox(width: 8),
                                Text(
                                  'Assigned Classes',
                                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                            const Divider(),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: (_teacherData!['assigned_classes'] as List).map<Widget>((className) {
                                return Chip(
                                  label: Text(className.toString()),
                                  backgroundColor: const Color(0xFF3F51B5).withOpacity(0.1),
                                  avatar: const Icon(Icons.group, size: 16, color: Color(0xFF3F51B5)),
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildStatCard({
    required String title,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Expanded(
      child: Card(
        elevation: 4,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Icon(icon, color: color, size: 32),
              const SizedBox(height: 8),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF3F51B5),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  color: Colors.black54,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfoCard(String title, List<Widget> content) {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.info_outline,
                  color: const Color(0xFF3F51B5),
                ),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const Divider(),
            ...content,
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.black54,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTodayPage() {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    if (_teacherData == null) return const Center(child: Text('No teacher data found'));

    final String today = DateFormat('EEEE').format(DateTime.now());

    return Stack(
      children: [
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                const Color(0xFF3F51B5).withOpacity(0.05),
                Colors.white,
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 30, 20, 15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Today's Schedule",
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF3F51B5),
                    ),
                  ),
                  Text(
                    "${DateFormat('EEEE, MMMM d').format(DateTime.now())}",
                    style: TextStyle(
                      fontSize: 16,
                      color: Colors.grey[600],
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _fetchTodaysClasses(today),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  if (snapshot.hasError) {
                    return Center(
                      child: Text('Error: ${snapshot.error}'),
                    );
                  }

                  final classes = snapshot.data ?? [];

                  if (classes.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.event_busy,
                            size: 80,
                            color: Colors.grey[400],
                          ),
                          const SizedBox(height: 16),
                          Text(
                            "No classes scheduled for today",
                            style: TextStyle(
                              fontSize: 18,
                              color: Colors.grey[600],
                            ),
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            icon: const Icon(Icons.add),
                            label: const Text("Create Universal Session"),
                            onPressed: _showCreateUniversalSessionDialog,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF3F51B5),
                              foregroundColor: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  return Stack(
                    children: [
                      ListView.builder(
                        padding: const EdgeInsets.only(bottom: 80),
                        itemCount: classes.length,
                        itemBuilder: (context, index) {
                          final classInfo = classes[index];
                          return _buildClassCard(classInfo);
                        },
                      ),
                      Positioned(
                        right: 20,
                        bottom: 20,
                        child: FloatingActionButton(
                          heroTag: "createSessionBtn",
                          onPressed: _showCreateUniversalSessionDialog,
                          backgroundColor: const Color(0xFF3F51B5),
                          foregroundColor: Colors.white,
                          elevation: 4,
                          child: const Icon(Icons.add),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<List<Map<String, dynamic>>> _fetchTodaysClasses(String dayName) async {
    try {
      if (_teacherData == null) return [];

      final teacherName = _teacherData!['name'];
      final teacherId = _teacherData!['teacher_id'];

      final classesSnapshot = await _firestore.collection('classes').get();

      List<Map<String, dynamic>> todayClasses = [];

      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());

      for (var doc in classesSnapshot.docs) {
        final classData = doc.data();
        final List<dynamic> timetable = classData['timetable'] ?? [];

        for (var entry in timetable) {
          final mapEntry = Map<String, dynamic>.from(entry);

          if ((mapEntry['teacher'] == teacherName || mapEntry['teacher_id'] == teacherId)
              && mapEntry['day'] == dayName) {
            mapEntry['className'] = classData['name'];
            mapEntry['classId'] = doc.id;

            final attendanceSnapshot = await _firestore
                .collection('attendance')
                .where('className', isEqualTo: classData['name'])
                .where('date', isEqualTo: today)
                .where('subject', isEqualTo: mapEntry['subject'])
                .get();

            mapEntry['attendanceMarked'] = attendanceSnapshot.docs.isNotEmpty;
            if (attendanceSnapshot.docs.isNotEmpty) {
              mapEntry['attendanceId'] = attendanceSnapshot.docs.first.id;
            }

            todayClasses.add(mapEntry);
          }
        }
      }

      final universalSessionsSnapshot = await _firestore
          .collection('universal_sessions')
          .where('created_by', isEqualTo: teacherId)
          .where('date', isEqualTo: today)
          .get();

      for (var doc in universalSessionsSnapshot.docs) {
        final sessionData = doc.data();

        final attendanceSnapshot = await _firestore
            .collection('universal_attendance')
            .where('session_id', isEqualTo: doc.id)
            .get();

        final universalSession = {
          'className': 'Universal Session',
          'subject': sessionData['name'],
          'fromTime': sessionData['start_time'],
          'toTime': sessionData['end_time'],
          'day': dayName,
          'venue': sessionData['venue'],
          'isUniversal': true,
          'id': doc.id,
          'attendanceMarked': attendanceSnapshot.docs.isNotEmpty,
        };

        if (attendanceSnapshot.docs.isNotEmpty) {
          universalSession['attendanceId'] = attendanceSnapshot.docs.first.id;
        }

        todayClasses.add(universalSession);
      }

      todayClasses.sort((a, b) {
        final aTime = _parseTime(a['fromTime']);
        final bTime = _parseTime(b['fromTime']);
        return aTime.compareTo(bTime);
      });

      return todayClasses;
    } catch (e) {
      debugPrint('Error fetching today\'s classes: $e');
      return [];
    }
  }

  DateTime _parseTime(String timeString) {
    final parts = timeString.split(' ');
    final timeParts = parts[0].split(':');
    int hour = int.parse(timeParts[0]);
    final int minute = int.parse(timeParts[1]);

    if (parts[1] == 'PM' && hour < 12) {
      hour += 12;
    }
    if (parts[1] == 'AM' && hour == 12) {
      hour = 0;
    }

    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day, hour, minute);
  }

  Widget _buildClassCard(Map<String, dynamic> classInfo) {
    final bool isUniversal = classInfo['isUniversal'] ?? false;
    final bool attendanceMarked = classInfo['attendanceMarked'] ?? false;

    final now = DateTime.now();
    final DateTime startTime = _parseTime(classInfo['fromTime']);
    final DateTime endTime = _parseTime(classInfo['toTime']);

    final bool isPast = endTime.isBefore(now);
    final bool isCurrent = startTime.isBefore(now) && endTime.isAfter(now);
    final bool isUpcoming = startTime.isAfter(now);

    Color cardColor;
    if (attendanceMarked) {
      cardColor = Colors.green.withOpacity(0.1);
    } else if (isPast) {
      cardColor = Colors.red.withOpacity(0.1);
    } else if (isCurrent) {
      cardColor = Colors.orange.withOpacity(0.1);
    } else {
      cardColor = Colors.grey.withOpacity(0.05);
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 10,
            offset: const Offset(0, 5),
          ),
        ],
        border: Border.all(
          color: cardColor,
          width: 2,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            if (attendanceMarked) {
              _showAttendanceOptionsDialog(classInfo);
            } else {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => SessionPage(sessionData: classInfo),
                ),
              ).then((_) {
                setState(() {});
              });
            }
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      classInfo['subject'],
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF3F51B5),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: attendanceMarked
                            ? Colors.green.withOpacity(0.1)
                            : isPast
                            ? Colors.red.withOpacity(0.1)
                            : isCurrent
                            ? Colors.orange.withOpacity(0.1)
                            : Colors.grey.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        attendanceMarked
                            ? 'Marked'
                            : isPast
                            ? 'Missed'
                            : isCurrent
                            ? 'Current'
                            : 'Upcoming',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: attendanceMarked
                              ? Colors.green
                              : isPast
                              ? Colors.red
                              : isCurrent
                              ? Colors.orange
                              : Colors.grey[700],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  classInfo['className'],
                  style: TextStyle(
                    fontSize: 16,
                    color: Colors.grey[800],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(
                      Icons.access_time,
                      size: 16,
                      color: Colors.grey[600],
                    ),
                    const SizedBox(width: 8),
                    Text(
                      "${classInfo['fromTime']} - ${classInfo['toTime']}",
                      style: TextStyle(
                        color: Colors.grey[600],
                      ),
                    ),
                    const SizedBox(width: 16),
                    if (classInfo['venue'] != null) ...[
                      Icon(
                        Icons.location_on,
                        size: 16,
                        color: Colors.grey[600],
                      ),
                      const SizedBox(width: 8),
                      Text(
                        classInfo['venue'],
                        style: TextStyle(
                          color: Colors.grey[600],
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                if (isUniversal)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3F51B5).withOpacity(0.1),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      'Universal Session',
                      style: TextStyle(
                        fontSize: 12,
                        color: const Color(0xFF3F51B5),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showAttendanceOptionsDialog(Map<String, dynamic> classInfo) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Attendance Options'),
        content: const Text('What would you like to do with this attendance?'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => AttendanceDetailsPage(
                    sessionData: {
                      ...classInfo,
                      'date': DateFormat('yyyy-MM-dd').format(DateTime.now()),
                    },
                  ),
                ),
              );
            },
            child: const Text('View Details'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _generateAttendanceReport(classInfo);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF3F51B5),
              foregroundColor: Colors.white,
            ),
            child: const Text('Generate Report'),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviousAttendancePage() {
    return Stack(
      children: [
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                const Color(0xFF3F51B5).withOpacity(0.05),
                Colors.white,
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
        ),
        Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 30, 20, 15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Previous Attendance",
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF3F51B5),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(15),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.05),
                          blurRadius: 10,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          "Select Date",
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF3F51B5),
                          ),
                        ),
                        const SizedBox(height: 16),
                        GestureDetector(
                          onTap: () async {
                            final DateTime? picked = await showDatePicker(
                              context: context,
                              initialDate: _selectedDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime.now(),
                              builder: (context, child) {
                                return Theme(
                                  data: Theme.of(context).copyWith(
                                    colorScheme: const ColorScheme.light(
                                      primary: Color(0xFF3F51B5),
                                      onPrimary: Colors.white,
                                      surface: Colors.white,
                                    ),
                                  ),
                                  child: child!,
                                );
                              },
                            );
                            if (picked != null) {
                              setState(() {
                                _selectedDate = picked;
                              });
                              _loadPreviousAttendance(picked);
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.grey[300]!),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  DateFormat('EEEE, MMMM d, yyyy').format(_selectedDate),
                                  style: TextStyle(
                                    fontSize: 16,
                                    color: Colors.grey[800],
                                  ),
                                ),
                                const Icon(
                                  Icons.calendar_today,
                                  color: Color(0xFF3F51B5),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: _loadingPreviousClasses
                  ? const Center(child: CircularProgressIndicator())
                  : _previousClasses.isEmpty
                  ? Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.event_busy,
                      size: 80,
                      color: Colors.grey[400],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      "No classes found for this date",
                      style: TextStyle(
                        fontSize: 18,
                        color: Colors.grey[600],
                      ),
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.calendar_today),
                      label: const Text("Select Another Date"),
                      onPressed: () async {
                        final DateTime? picked = await showDatePicker(
                          context: context,
                          initialDate: _selectedDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime.now(),
                        );
                        if (picked != null) {
                          setState(() {
                            _selectedDate = picked;
                          });
                          _loadPreviousAttendance(picked);
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF3F51B5),
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              )
                  : ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                itemCount: _previousClasses.length,
                itemBuilder: (context, index) {
                  final classInfo = _previousClasses[index];
                  return _buildPreviousClassCard(classInfo);
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPreviousClassCard(Map<String, dynamic> classInfo) {
    final bool hasAttendance = classInfo['hasAttendance'] ?? false;
    final bool isUniversal = classInfo['isUniversal'] ?? false;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 10,
            offset: const Offset(0, 5),
          ),
        ],
        border: Border.all(
          color: hasAttendance ? Colors.green.withOpacity(0.3) : Colors.red.withOpacity(0.3),
          width: 2,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            if (hasAttendance) {
              showModalBottomSheet(
                context: context,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                ),
                builder: (context) {
                  return Container(
                    padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          "Attendance Options",
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF3F51B5),
                          ),
                        ),
                        const SizedBox(height: 20),
                        ListTile(
                          leading: const Icon(Icons.remove_red_eye, color: Color(0xFF3F51B5)),
                          title: const Text("View Attendance Details"),
                          onTap: () {
                            Navigator.pop(context);
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => AttendanceDetailsPage(
                                  sessionData: {
                                    ...classInfo,
                                    'date': DateFormat('yyyy-MM-dd').format(_selectedDate),
                                  },
                                ),
                              ),
                            );
                          },
                        ),
                        ListTile(
                          leading: const Icon(Icons.picture_as_pdf, color: Color(0xFF3F51B5)),
                          title: const Text("Generate PDF Report"),
                          onTap: () {
                            Navigator.pop(context);
                            _generateAttendanceReport(classInfo);
                          },
                        ),
                      ],
                    ),
                  );
                },
              );
            } else {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text("No attendance data available for this class"),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            }
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        classInfo['subject'],
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF3F51B5),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: hasAttendance
                            ? Colors.green.withOpacity(0.1)
                            : Colors.red.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        hasAttendance ? 'Marked' : 'Not Marked',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: hasAttendance ? Colors.green : Colors.red,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  classInfo['className'],
                  style: TextStyle(
                    fontSize: 16,
                    color: Colors.grey[800],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(
                      Icons.access_time,
                      size: 16,
                      color: Colors.grey[600],
                    ),
                    const SizedBox(width: 8),
                    Text(
                      "${classInfo['fromTime']} - ${classInfo['toTime']}",
                      style: TextStyle(
                        color: Colors.grey[600],
                      ),
                    ),
                    if (classInfo['venue'] != null) ...[
                      const SizedBox(width: 16),
                      Icon(
                        Icons.location_on,
                        size: 16,
                        color: Colors.grey[600],
                      ),
                      const SizedBox(width: 8),
                      Text(
                        classInfo['venue'],
                        style: TextStyle(
                          color: Colors.grey[600],
                        ),
                      ),
                    ],
                  ],
                ),
                if (hasAttendance) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Icon(
                        Icons.people,
                        size: 16,
                        color: Color(0xFF3F51B5),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        "Attendance: ${classInfo['presentCount']} / ${classInfo['totalCount']} (${classInfo['totalCount'] > 0 ? ((classInfo['presentCount'] / classInfo['totalCount']) * 100).toStringAsFixed(1) : 0}%)",
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF3F51B5),
                        ),
                      ),
                    ],
                  ),
                ],
                if (isUniversal) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3F51B5).withOpacity(0.1),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'Universal Session',
                      style: TextStyle(
                        fontSize: 12,
                        color: Color(0xFF3F51B5),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> pages = [
      _buildProfilePage(),
      _buildTodayPage(),
      _buildPreviousAttendancePage(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Teacher Dashboard',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        centerTitle: true,
        backgroundColor: const Color(0xFF3F51B5),
        elevation: 4,
        actions: [
          IconButton(
            icon: const Icon(Icons.logout, color: Colors.white),
            onPressed: _signOut,
            tooltip: 'Logout',
          ),
        ],
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        transitionBuilder: (Widget child, Animation<double> animation) {
          return FadeTransition(opacity: animation, child: child);
        },
        child: pages[_currentIndex],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.1),
              blurRadius: 10,
              offset: const Offset(0, -5),
            ),
          ],
        ),
        child: BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: (index) {
            setState(() {
              _currentIndex = index;
              if (index == 2) {
                _loadPreviousAttendance(_selectedDate);
              }
            });
          },
          backgroundColor: Colors.white,
          selectedItemColor: const Color(0xFF3F51B5),
          unselectedItemColor: Colors.grey[600],
          showSelectedLabels: true,
          showUnselectedLabels: true,
          type: BottomNavigationBarType.fixed,
          elevation: 0,
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.person),
              label: 'Profile',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.calendar_today),
              label: 'Today',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.history),
              label: 'Previous Attendance',
            ),
          ],
        ),
      ),
    );
  }
}

class AttendanceDetailsPage extends StatelessWidget {
  final Map<String, dynamic> sessionData;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  AttendanceDetailsPage({required this.sessionData});

  Future<List<Map<String, dynamic>>> _fetchAttendanceDetails() async {
    final bool isUniversal = sessionData['isUniversal'] ?? false;
    List<Map<String, dynamic>> presentStudents = [];

    if (isUniversal) {
      final attendanceDoc = await _firestore
          .collection('universal_attendance')
          .doc(sessionData['attendanceId'])
          .get();

      if (attendanceDoc.exists) {
        final attendanceData = attendanceDoc.data()!;
        final Map<String, dynamic> attendanceMap = Map<String, dynamic>.from(attendanceData['attendance'] ?? {});

        for (var studentId in attendanceMap.keys) {
          if (attendanceMap[studentId] == true) {
            final studentDoc = await _firestore
                .collection('students')
                .where('student_id', isEqualTo: studentId)
                .limit(1)
                .get();

            if (studentDoc.docs.isNotEmpty) {
              final studentData = studentDoc.docs.first.data();
              presentStudents.add({
                'id': studentId,
                'name': studentData['name'] ?? 'Unknown',
              });
            } else {
              presentStudents.add({
                'id': studentId,
                'name': 'Unknown Student',
              });
            }
          }
        }
      }
    } else {
      final attendanceDoc = await _firestore
          .collection('attendance')
          .doc(sessionData['attendanceId'])
          .get();

      if (attendanceDoc.exists) {
        final attendanceData = attendanceDoc.data()!;
        final List<dynamic> presentStudentIds = attendanceData['presentStudentIds'] ?? [];

        for (var studentId in presentStudentIds) {
          final studentDoc = await _firestore
              .collection('students')
              .where('student_id', isEqualTo: studentId)
              .limit(1)
              .get();

          if (studentDoc.docs.isNotEmpty) {
            final studentData = studentDoc.docs.first.data();
            presentStudents.add({
              'id': studentId,
              'name': studentData['name'] ?? 'Unknown',
            });
          } else {
            presentStudents.add({
              'id': studentId,
              'name': 'Unknown Student',
            });
          }
        }
      }
    }

    presentStudents.sort((a, b) => a['name'].compareTo(b['name']));
    return presentStudents;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${sessionData['subject']} - Attendance',
          style: const TextStyle(color: Colors.white),
        ),
        backgroundColor: const Color(0xFF3F51B5),
        elevation: 4,
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              const Color(0xFF3F51B5).withOpacity(0.05),
              Colors.white,
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Class: ${sessionData['className']}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Date: ${sessionData['date']}',
                    style: const TextStyle(fontSize: 16),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Time: ${sessionData['fromTime']} - ${sessionData['toTime']}',
                    style: const TextStyle(fontSize: 16),
                  ),
                  if (sessionData['venue'] != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Venue: ${sessionData['venue']}',
                      style: const TextStyle(fontSize: 16),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _fetchAttendanceDetails(),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(child: Text('Error: ${snapshot.error}'));
                  }
                  final presentStudents = snapshot.data ?? [];

                  if (presentStudents.isEmpty) {
                    return const Center(child: Text('No students marked present.'));
                  }

                  return ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    itemCount: presentStudents.length,
                    itemBuilder: (context, index) {
                      final student = presentStudents[index];
                      return Card(
                        elevation: 2,
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        child: ListTile(
                          leading: const Icon(Icons.person, color: Color(0xFF3F51B5)),
                          title: Text(student['name']),
                          subtitle: Text('ID: ${student['id']}'),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}