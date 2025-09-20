import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fluttertoast/fluttertoast.dart';

class StudentPage extends StatefulWidget {
  const StudentPage({super.key});

  @override
  State<StudentPage> createState() => _StudentPageState();
}

class _StudentPageState extends State<StudentPage> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Controllers for the add student form
  final TextEditingController nameController = TextEditingController();
  final TextEditingController rollNoController = TextEditingController();
  final TextEditingController emailController = TextEditingController();

  // Dropdown values
  String selectedYear = 'FE';
  String selectedBatch = 'B1';
  String? selectedClass;
  List<String> classNames = [];
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _fetchClassNames();
    nameController.addListener(_updateTempPassword);
    rollNoController.addListener(_updateTempPassword);
  }

  @override
  void dispose() {
    _tabController.dispose();
    nameController.dispose();
    rollNoController.dispose();
    emailController.dispose();
    super.dispose();
  }

  /// Fetch class names from Firestore
  Future<void> _fetchClassNames() async {
    try {
      final snapshot = await FirebaseFirestore.instance.collection('classes').get();
      if (!mounted) return;
      final List<String> names = snapshot.docs
          .map((doc) => doc.data())
          .where((data) => data != null && data['name'] != null)
          .map((data) => data['name'] as String)
          .toList();
      setState(() {
        classNames = names;
        if (classNames.isNotEmpty) {
          selectedClass = classNames.first;
        }
      });
    } catch (e) {
      _showToast("Failed to fetch classes: $e", isError: true);
    }
  }

  /// Generate a temporary password
  String _generateTempPassword(String name, String rollNo) {
    if (name.trim().isEmpty || rollNo.length < 4) return "";
    List<String> parts = name.trim().split(" ");
    String initials;
    if (parts.length >= 2) {
      initials = parts.first.substring(0, 2).toLowerCase() +
          parts.last.substring(0, 2).toLowerCase();
    } else {
      initials = name.substring(0, 2).toLowerCase() + name.substring(0, 2).toLowerCase();
    }
    String lastFour = rollNo.substring(rollNo.length - 4);
    return initials + lastFour;
  }

  void _updateTempPassword() {
    // Placeholder for real-time password preview if needed
  }

  /// Show toast messages
  void _showToast(String message, {bool isError = false}) {
    Fluttertoast.showToast(
      msg: message,
      toastLength: Toast.LENGTH_SHORT,
      gravity: ToastGravity.BOTTOM,
      backgroundColor: isError ? Colors.red : Colors.green,
      textColor: Colors.white,
    );
  }

  /// Validate email format
  bool _isValidEmail(String email) {
    final emailRegex = RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$');
    return emailRegex.hasMatch(email);
  }

  /// Add a new student
  Future<void> _addStudent() async {
    setState(() {
      _isLoading = true;
    });

    String name = nameController.text.trim();
    String rollNo = rollNoController.text.trim();
    String email = emailController.text.trim();

    if (name.isEmpty || rollNo.isEmpty || email.isEmpty || selectedClass == null) {
      _showToast("Please fill all fields", isError: true);
      setState(() => _isLoading = false);
      return;
    }
    if (!_isValidEmail(email)) {
      _showToast("Please enter a valid email address", isError: true);
      setState(() => _isLoading = false);
      return;
    }

    try {
      // Check for existing roll number
      final rollNoDoc = await FirebaseFirestore.instance
          .collection('students')
          .doc(rollNo)
          .get();
      if (rollNoDoc.exists) {
        _showToast("Roll number already exists", isError: true);
        setState(() => _isLoading = false);
        return;
      }

      // Check for existing email
      final emailQuery = await FirebaseFirestore.instance
          .collection('students')
          .where('email', isEqualTo: email)
          .limit(1)
          .get();
      if (emailQuery.docs.isNotEmpty) {
        _showToast("Email already in use", isError: true);
        setState(() => _isLoading = false);
        return;
      }

      String password = _generateTempPassword(name, rollNo);
      if (password.isEmpty) {
        _showToast("Invalid name or roll number for password generation", isError: true);
        setState(() => _isLoading = false);
        return;
      }

      final FirebaseAuth auth = FirebaseAuth.instance;
      final FirebaseFirestore firestore = FirebaseFirestore.instance;

      UserCredential userCredential = await auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );

      await userCredential.user?.updateDisplayName(name);

      final studentRef = firestore.collection('students').doc(rollNo);
      Map<String, dynamic> studentData = {
        'uid': userCredential.user!.uid,
        'name': name,
        'roll_no': rollNo,
        'year': selectedYear,
        'batch': selectedBatch,
        'class': selectedClass,
        'email': email,
        'temp_password': password,
        'password_changed': false,
        'created_at': FieldValue.serverTimestamp(),
        'updated_at': FieldValue.serverTimestamp(),
      };

      await studentRef.set(studentData);
      await auth.signOut();

      _showToast("Student Added: $name (Roll No: $rollNo)");

      nameController.clear();
      rollNoController.clear();
      emailController.clear();
      setState(() {
        selectedYear = 'FE';
        selectedBatch = 'B1';
        selectedClass = classNames.isNotEmpty ? classNames.first : null;
        _isLoading = false;
      });
    } catch (e) {
      String errorMessage = "Failed to add student: $e";
      if (e is FirebaseAuthException) {
        errorMessage = switch (e.code) {
          'email-already-in-use' => "Email already in use",
          'invalid-email' => "Invalid email format",
          _ => "Authentication error: ${e.message}",
        };
      }
      _showToast(errorMessage, isError: true);
      setState(() => _isLoading = false);
    }
  }

  /// Show dialog to edit student details
  void _showEditDialog(Map<String, dynamic> studentData) {
    String name = studentData['name'];
    String selectedYear = studentData['year'];
    String selectedBatch = studentData['batch'];
    String? selectedClass = studentData['class'];

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Row(
                children: [
                  const Icon(Icons.edit, color: Color(0xFF3F51B5)),
                  const SizedBox(width: 10),
                  const Text('Edit Student',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF3F51B5),
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF3F51B5).withOpacity(0.05),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.badge, size: 16, color: Color(0xFF3F51B5)),
                              const SizedBox(width: 8),
                              Text(
                                'Roll No: ${studentData['roll_no']}',
                                style: const TextStyle(fontWeight: FontWeight.w500),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              const Icon(Icons.email, size: 16, color: Color(0xFF3F51B5)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Email: ${studentData['email']}',
                                  style: const TextStyle(fontWeight: FontWeight.w500),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 15),
                    TextFormField(
                      initialValue: name,
                      decoration: InputDecoration(
                        labelText: 'Name',
                        prefixIcon: const Icon(Icons.person, color: Color(0xFF3F51B5)),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF3F51B5), width: 2),
                        ),
                      ),
                      onChanged: (value) => name = value,
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: selectedYear,
                      decoration: InputDecoration(
                        labelText: 'Year',
                        prefixIcon: const Icon(Icons.calendar_today, color: Color(0xFF3F51B5)),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF3F51B5), width: 2),
                        ),
                      ),
                      items: ['FE', 'SE', 'TE', 'BE']
                          .map((year) => DropdownMenuItem(value: year, child: Text(year)))
                          .toList(),
                      onChanged: (value) => setState(() => selectedYear = value!),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: selectedBatch,
                      decoration: InputDecoration(
                        labelText: 'Batch',
                        prefixIcon: const Icon(Icons.group, color: Color(0xFF3F51B5)),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF3F51B5), width: 2),
                        ),
                      ),
                      items: ['B1', 'B2', 'B3']
                          .map((batch) => DropdownMenuItem(value: batch, child: Text(batch)))
                          .toList(),
                      onChanged: (value) => setState(() => selectedBatch = value!),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: selectedClass,
                      decoration: InputDecoration(
                        labelText: 'Class',
                        prefixIcon: const Icon(Icons.class_, color: Color(0xFF3F51B5)),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF3F51B5), width: 2),
                        ),
                      ),
                      items: classNames
                          .map((className) => DropdownMenuItem(value: className, child: Text(className)))
                          .toList(),
                      onChanged: (value) => setState(() => selectedClass = value),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF3F51B5),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  ),
                  onPressed: () async {
                    if (name.isEmpty || selectedClass == null) {
                      _showToast('Please fill all fields', isError: true);
                      return;
                    }
                    try {
                      await FirebaseFirestore.instance
                          .collection('students')
                          .doc(studentData['roll_no'])
                          .update({
                        'name': name,
                        'year': selectedYear,
                        'batch': selectedBatch,
                        'class': selectedClass,
                        'updated_at': FieldValue.serverTimestamp(),
                      });
                      Navigator.pop(context);
                      _showToast('Student updated successfully');
                    } catch (e) {
                      _showToast('Failed to update student: $e', isError: true);
                    }
                  },
                  child: const Text('Save Changes'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Show confirmation dialog to delete student
  void _confirmDelete(String rollNo) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: Colors.red),
              const SizedBox(width: 10),
              const Text('Confirm Deletion', style: TextStyle(color: Colors.red)),
            ],
          ),
          content: const Text(
            'Are you sure you want to delete this student? This action cannot be undone.',
            style: TextStyle(fontSize: 16),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () async {
                try {
                  await FirebaseFirestore.instance
                      .collection('students')
                      .doc(rollNo)
                      .delete();
                  Navigator.pop(context);
                  _showToast('Student deleted successfully');
                } catch (e) {
                  _showToast('Failed to delete student: $e', isError: true);
                }
              },
              child: const Text('Delete Student'),
            ),
          ],
        );
      },
    );
  }

  /// Add student tab
  Widget _buildAddStudentTab() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Colors.white, const Color(0xFF3F51B5).withOpacity(0.05)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 20.0),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
        // Header with icon
        Row(
        children: [
        Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFF3F51B5).withOpacity(0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(
          Icons.person_add_alt_1,
          color: Color(0xFF3F51B5),
          size: 30,
        ),
      ),
      const SizedBox(width: 15),
      const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Add Student",
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.bold,
              color: Color(0xFF3F51B5),
            ),
          ),
          Text(
            "Enter student details below",
            style: TextStyle(
              fontSize: 14,
              color: Colors.grey,
            ),
          ),
        ],
      ),
      ],
    ),
    const SizedBox(height: 30),

    // Name Field
    const Text(
    "Student Information",
    style: TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.bold,
    color: Color(0xFF3F51B5),
    ),
    ),
    const SizedBox(height: 15),

    // Name field with shadow
    Container(
    decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(12),
    boxShadow: [
    BoxShadow(
    color: Colors.black.withOpacity(0.05),
    blurRadius: 10,
    offset: const Offset(0, 4),
    ),
    ],
    ),
    child: TextFormField(
    controller: nameController,
    decoration: InputDecoration(
    labelText: 'Student Name',
    hintText: 'Enter full name',
    prefixIcon: const Icon(Icons.person, color: Color(0xFF3F51B5)),
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide.none,
    ),
    enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: Colors.grey.shade200),
    ),
    focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: Color(0xFF3F51B5), width: 2),
    ),
    ),
    textInputAction: TextInputAction.next,
    ),
    ),

    const SizedBox(height: 20),

    // Roll No field
    Container(
    decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(12),
    boxShadow: [
    BoxShadow(
    color: Colors.black.withOpacity(0.05),
    blurRadius: 10,
    offset: const Offset(0, 4),
    ),
    ],
    ),
    child: TextFormField(
    controller: rollNoController,
    decoration: InputDecoration(
    labelText: 'Roll No',
    hintText: 'Enter roll number',
    prefixIcon: const Icon(Icons.badge, color: Color(0xFF3F51B5)),
    helperText: 'This will be used as the student ID',
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide.none,
    ),
    enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: Colors.grey.shade200),
    ),
    focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: Color(0xFF3F51B5), width: 2),
    ),
    ),
    textInputAction: TextInputAction.next,
    ),
    ),

    const SizedBox(height: 20),

    // Email field
    Container(
    decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(12),
    boxShadow: [
    BoxShadow(
    color: Colors.black.withOpacity(0.05),
    blurRadius: 10,
    offset: const Offset(0, 4),
    ),
    ],
    ),
    child: TextFormField(
    controller: emailController,
    decoration: InputDecoration(
    labelText: 'Email',
    hintText: 'Enter student email',
    prefixIcon: const Icon(Icons.email, color: Color(0xFF3F51B5)),
    helperText: 'Used for login and password recovery',
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide.none,
    ),
    enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: Colors.grey.shade200),
    ),
    focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: Color(0xFF3F51B5), width: 2),
    ),
    ),
    keyboardType: TextInputType.emailAddress,
    textInputAction: TextInputAction.next,
    ),
    ),

    const SizedBox(height: 20),

    // Password field (read-only)
    Container(
    decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(12),
    boxShadow: [
    BoxShadow(
    color: Colors.black.withOpacity(0.05),
    blurRadius: 10,
    offset: const Offset(0, 4),
    ),
    ],
    ),
    child: TextFormField(
    controller: TextEditingController(
    text: _generateTempPassword(nameController.text, rollNoController.text)
    ),
    readOnly: true,
    decoration: InputDecoration(
    labelText: 'Temporary Password',
    hintText: 'Auto-generated',
    prefixIcon: const Icon(Icons.key, color: Color(0xFF3F51B5)),
    suffixIcon: const Tooltip(
    message: 'First 2 letters of first and last name + last 4 digits of roll no',
    child: Icon(Icons.info_outline, color: Color(0xFF03DAC6)),
    ),
    helperText: 'Auto-generated: first 2 letters of names + last 4 digits of roll no',
    filled: true,
    fillColor: const Color(0xFFF5F5F5),
    border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide.none,
    ),
    enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: Colors.grey.shade300),
    ),
    ),
    ),
    ),

    const SizedBox(height: 30),

    // Class Information section
    Row(
    children: [
    const Icon(Icons.school, color: Color(0xFF3F51B5)),
    const SizedBox(width: 10),
    const Text(
    "Class Information",
    style: TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.bold,
    color: Color(0xFF3F51B5),
    ),
    ),
    ],
    ),
    const SizedBox(height: 20),

    // Year selection - Custom implementation
    Container(
    decoration: BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(12),
    boxShadow: [
    BoxShadow(
    color: Colors.black.withOpacity(0.05),
    blurRadius: 10,
    offset: const Offset(0, 4),
    ),
    ],
    ),
    child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
    const Padding(
    padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
    child: Text(
    "Select Year",
    style: TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.bold,
    color: Color(0xFF3F51B5),
    ),
    ),
    ),
    Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    child: Row(
    children: ['FE', 'SE', 'TE', 'BE'].map((year) {
    bool isSelected = selectedYear == year;
    return Expanded(
    child: GestureDetector(
    onTap: () => setState(() => selectedYear = year),
    child: Container(
    margin: const EdgeInsets.symmetric(horizontal: 4),
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: BoxDecoration(
    color: isSelected ? const Color(0xFF3F51B5) : Colors.grey.shade100,
    borderRadius: BorderRadius.circular(8),
    border: Border.all(
    color: isSelected
    ? const Color(0xFF3F51B5)
        : Colors.grey.shade300,
    width: isSelected ? 2 : 1,
    ),
    ),
    child: Center(
    child: Text(
    year,
    style: TextStyle(
    fontWeight: FontWeight.bold,
    color: isSelected ? Colors.white : Colors.grey.shade700,
    ),
    ),
    ),
    ),
    ),
    );
    }).toList(),
    ),
    ),
    ],
    ),
    ),

    const SizedBox(height: 20),

    // Batch selection - Custom implementation
    Container(
    decoration: BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(12),
    boxShadow: [
    BoxShadow(
    color: Colors.black.withOpacity(0.05),
    blurRadius: 10,
    offset: const Offset(0, 4),
    ),
    ],
    ),
    child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
    const Padding(
    padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
    child: Text(
    "Select Batch",
    style: TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.bold,
    color: Color(0xFF3F51B5),
    ),
    ),
    ),
    Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    child: Row(
    children: ['B1', 'B2', 'B3'].map((batch) {
    bool isSelected = selectedBatch == batch;
    return Expanded(
    child: GestureDetector(
    onTap: () => setState(() => selectedBatch = batch),
    child: Container(
    margin: const EdgeInsets.symmetric(horizontal: 4),
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: BoxDecoration(
    color: isSelected ? const Color(0xFF3F51B5) : Colors.grey.shade100,
    borderRadius: BorderRadius.circular(8),
    border: Border.all(
    color: isSelected
    ? const Color(0xFF3F51B5)
        : Colors.grey.shade300,
    width: isSelected ? 2 : 1,
    ),
    ),
    child: Center(
    child: Text(
    batch,
    style: TextStyle(
    fontWeight: FontWeight.bold,
    color: isSelected ? Colors.white : Colors.grey.shade700,
    ),
    ),
    ),
    ),
    ),
    );
    }).toList(),
    ),
    ),
    ],
    ),
    ),

    const SizedBox(height: 20),

    // Class selection
              Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.05),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "Select Class",
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF3F51B5),
                      ),
                    ),
                    const SizedBox(height: 10),
                    classNames.isEmpty
                        ? Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF3F51B5),
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Text(
                            "Loading classes...",
                            style: TextStyle(color: Colors.grey),
                          ),
                        ],
                      ),
                    )
                        : DropdownButtonFormField<String>(
                      value: selectedClass,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      icon: const Icon(Icons.arrow_drop_down, color: Color(0xFF3F51B5)),
                      isExpanded: true,
                      dropdownColor: Colors.white,
                      items: classNames
                          .map((className) => DropdownMenuItem(
                        value: className,
                        child: Text(
                          className,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ))
                          .toList(),
                      onChanged: (value) => setState(() => selectedClass = value),
                    ),
                  ],
                ),
              ),

    const SizedBox(height: 30),

    // Add Student Button
    Container(
    width: double.infinity,
    height: 55,
    decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(12),
    boxShadow: [
    BoxShadow(
    color: const Color(0xFF3F51B5).withOpacity(0.3),
    blurRadius: 10,
    offset: const Offset(0, 5),
    ),
    ],
    ),
    child: ElevatedButton(
    onPressed: _isLoading ? null : _addStudent,
    style: ElevatedButton.styleFrom(
    backgroundColor: const Color(0xFF3F51B5),
    foregroundColor: Colors.white,
    elevation: 0,
    shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
    ),
    ),
    child: _isLoading
    ? Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
    const SizedBox(
    width: 20,
    height: 20,
    child: CircularProgressIndicator(
    color: Colors.white,
    strokeWidth: 2,
    ),
    ),
    const SizedBox(width: 10),
    Text(
    "Adding Student...",
    style: TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.bold,
    color: Colors.white.withOpacity(0.9),
    ),
    ),
    ],
    )
        : Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
    const Icon(Icons.add_circle, size: 24),
    const SizedBox(width: 10),
    const Text(
    "Add Student",
    style: TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.bold,
    ),
    ),
    ],
    ),
    ),
    ),
    ],
    ),
    ),
    );
  }

  /// View students tab with enhanced UI
  Widget _buildViewStudentsTab() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Colors.white, const Color(0xFF3F51B5).withOpacity(0.05)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Column(
        children: [
          // Header with search bar
          Container(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF3F51B5).withOpacity(0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.people_alt,
                        color: Color(0xFF3F51B5),
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 15),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Student List",
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF3F51B5),
                          ),
                        ),
                        Text(
                          "View, edit, and manage students",
                          style: TextStyle(
                            fontSize: 14,
                            color: Colors.grey,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(15),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.05),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: 'Search by name or roll number',
                      hintStyle: TextStyle(color: Colors.grey.shade400),
                      prefixIcon: Icon(Icons.search, color: Colors.grey.shade500),
                      suffixIcon: Icon(Icons.filter_list, color: Colors.grey.shade500),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(15),
                        borderSide: BorderSide.none,
                      ),
                      fillColor: Colors.white,
                      filled: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    onChanged: (value) {
                      // Search functionality can be implemented here
                    },
                  ),
                ),
              ],
            ),
          ),

          // Students List
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance.collection('students').snapshots(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const CircularProgressIndicator(color: Color(0xFF3F51B5)),
                        const SizedBox(height: 20),
                        Text(
                          "Loading students...",
                          style: TextStyle(
                            color: Colors.grey.shade600,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  );
                }

                if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.person_off,
                          size: 70,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(height: 20),
                        Text(
                          "No students available",
                          style: TextStyle(
                            color: Colors.grey.shade600,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          "Add students using the 'Add Student' tab",
                          style: TextStyle(
                            color: Colors.grey.shade500,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  );
                }

                final students = snapshot.data!.docs;
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                  itemCount: students.length,
                  itemBuilder: (context, index) {
                    final studentData = students[index].data() as Map<String, dynamic>;
                    final bool passwordChanged = studentData['password_changed'] ?? false;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.03),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        children: [
                          // Header with name and actions
                          Container(
                            padding: const EdgeInsets.fromLTRB(20, 18, 10, 18),
                            decoration: BoxDecoration(
                              color: const Color(0xFF3F51B5).withOpacity(0.05),
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(16),
                                topRight: Radius.circular(16),
                              ),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: Color(0xFF3F51B5).withOpacity(0.2),
                                  radius: 22,
                                  child: Text(
                                    (studentData['name'] ?? "?").substring(0, 1).toUpperCase(),
                                    style: const TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF3F51B5),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 15),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        studentData['name'] ?? 'Unknown',
                                        style: const TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.bold,
                                          color: Color(0xFF3F51B5),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.badge,
                                            size: 14,
                                            color: Colors.grey,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            studentData['roll_no'] ?? 'Unknown',
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: Colors.grey.shade700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                Row(
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.edit_rounded, color: Color(0xFF03DAC6)),
                                      onPressed: () => _showEditDialog(studentData),
                                      tooltip: 'Edit Student',
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_rounded, color: Colors.redAccent),
                                      onPressed: () => _confirmDelete(studentData['roll_no']),
                                      tooltip: 'Delete Student',
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),

                          // Student details
                          Container(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: _buildInfoItem(
                                        Icons.school,
                                        "Year",
                                        studentData['year'] ?? 'Unknown',
                                      ),
                                    ),
                                    Expanded(
                                      child: _buildInfoItem(
                                        Icons.group,
                                        "Batch",
                                        studentData['batch'] ?? 'Unknown',
                                      ),
                                    ),
                                    Expanded(
                                      child: _buildInfoItem(
                                        Icons.class_,
                                        "Class",
                                        studentData['class'] ?? 'Unknown',
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 15),
                                _buildInfoRow(
                                  Icons.email,
                                  "Email",
                                  studentData['email'] ?? 'Unknown',
                                ),
                                if (studentData.containsKey('temp_password') && !passwordChanged)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 15),
                                    child: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: Colors.orange.withOpacity(0.1),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: Colors.orange.withOpacity(0.3),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.vpn_key,
                                            size: 20,
                                            color: Colors.orange,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                const Text(
                                                  "Temporary Password",
                                                  style: TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.bold,
                                                    color: Colors.orange,
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  studentData['temp_password'],
                                                  style: const TextStyle(
                                                    fontSize: 13,
                                                    color: Colors.orange,
                                                  ),
                                                ),
                                              ],
                                            ),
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
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // Helper widget for student info items in a row
  Widget _buildInfoItem(IconData icon, String label, String value) {
    return Column(
      children: [
        Icon(icon, size: 20, color: const Color(0xFF3F51B5)),
        const SizedBox(height: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: Colors.grey.shade600,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  // Helper widget for info rows
  Widget _buildInfoRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 20, color: const Color(0xFF3F51B5)),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey.shade600,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              value,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF3F51B5),
          foregroundColor: Colors.white,
          elevation: 0,
          title: const Text(
            "Manage Students",
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _fetchClassNames,
              tooltip: 'Refresh Classes',
            ),
            const SizedBox(width: 10),
          ],
          bottom: TabBar(
            indicatorColor: Colors.white,
            indicatorWeight: 3,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white.withOpacity(0.7),
            labelStyle: const TextStyle(fontWeight: FontWeight.bold),
            tabs: const [
              Tab(
                icon: Icon(Icons.person_add),
                text: "Add Student",
              ),
              Tab(
                icon: Icon(Icons.list_alt),
                text: "View Students",
              ),
            ],
          ),
        ),
        body: TabBarView(
          controller: _tabController,
          children: [
            _buildAddStudentTab(),
            _buildViewStudentsTab(),
          ],
        ),
      ),
    );
  }
}