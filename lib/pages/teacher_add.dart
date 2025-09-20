import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fluttertoast/fluttertoast.dart';

class TeacherPage extends StatefulWidget {
  const TeacherPage({super.key});

  @override
  State<TeacherPage> createState() => _TeacherPageState();
}

class _TeacherPageState extends State<TeacherPage> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  final TextEditingController nameController = TextEditingController();
  final TextEditingController teacherIdController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController searchController = TextEditingController();

  bool _isLoading = false;
  bool _isEditing = false;
  String _currentTeacherId = '';
  List<String> classNames = []; // List of class names from Firestore
  List<String> selectedClasses = []; // Classes assigned to this teacher
  String searchQuery = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _fetchClassNames(); // Load class names from Firestore

    // Listen for tab changes to clear search when switching tabs
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) {
        searchController.clear();
        setState(() {
          searchQuery = '';
        });
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    nameController.dispose();
    teacherIdController.dispose();
    emailController.dispose();
    searchController.dispose();
    super.dispose();
  }

  /// Fetch class names from Firestore collection 'classes'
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
      });
    } catch (e) {
      _showToast("Failed to fetch classes: ${e.toString()}", isError: true);
    }
  }

  /// Generate a temporary password based on teacher ID and the first four initials of the teacher's name.
  String _generateTempPassword(String teacherId, String name) {
    String trimmedName = name.trim();
    String initials = "";
    if (trimmedName.isNotEmpty) {
      initials = trimmedName.replaceAll(RegExp(r'\s+'), '');
      if (initials.length > 4) {
        initials = initials.substring(0, 4);
      }
    }
    return teacherId + initials;
  }

  /// Show toast messages.
  void _showToast(String message, {bool isError = false}) {
    Fluttertoast.showToast(
      msg: message,
      toastLength: Toast.LENGTH_SHORT,
      gravity: ToastGravity.BOTTOM,
      backgroundColor: isError ? Colors.red : Colors.green,
      textColor: Colors.white,
    );
  }

  /// Validate email format.
  bool _isValidEmail(String email) {
    final emailRegex = RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$');
    return emailRegex.hasMatch(email);
  }

  /// Clear form fields and reset state
  void _resetForm() {
    setState(() {
      _isEditing = false;
      _currentTeacherId = '';
      selectedClasses = [];
      nameController.clear();
      teacherIdController.clear();
      emailController.clear();
    });
  }

  /// Set form fields for editing
  void _setFormForEditing(Map<String, dynamic> teacherData) {
    setState(() {
      _isEditing = true;
      _currentTeacherId = teacherData['teacher_id'];
      nameController.text = teacherData['name'] ?? '';
      teacherIdController.text = teacherData['teacher_id'] ?? '';
      emailController.text = teacherData['email'] ?? '';
      selectedClasses = List<String>.from(teacherData['assigned_classes'] as List<dynamic>? ?? []);
      _tabController.animateTo(0);
    });
  }

  /// Add or update teacher details in Firebase Auth and Firestore.
  Future<void> _saveTeacher() async {
    setState(() {
      _isLoading = true;
    });

    String name = nameController.text.trim();
    String teacherId = teacherIdController.text.trim();
    String email = emailController.text.trim();

    if (name.isEmpty || teacherId.isEmpty || email.isEmpty) {
      _showToast("Please fill all fields", isError: true);
      setState(() {
        _isLoading = false;
      });
      return;
    }
    if (!_isValidEmail(email)) {
      _showToast("Please enter a valid email address", isError: true);
      setState(() {
        _isLoading = false;
      });
      return;
    }
    if (selectedClasses.isEmpty) {
      _showToast("Please assign at least one class", isError: true);
      setState(() {
        _isLoading = false;
      });
      return;
    }

    try {
      if (_isEditing) {
        await _updateTeacher(name, teacherId, email);
      } else {
        await _addNewTeacher(name, teacherId, email);
      }
      _resetForm();
      setState(() {
        _isLoading = false;
      });
    } catch (e) {
      String errorMessage = "Failed to ${_isEditing ? 'update' : 'add'} teacher";
      if (e is FirebaseAuthException) {
        switch (e.code) {
          case 'email-already-in-use':
            errorMessage = "Email already in use by another account";
            break;
          case 'invalid-email':
            errorMessage = "Invalid email format";
            break;
          default:
            errorMessage = "Authentication error: ${e.message}";
        }
      } else {
        errorMessage = "Error: ${e.toString()}";
      }
      _showToast(errorMessage, isError: true);
      setState(() {
        _isLoading = false;
      });
    }
  }

  /// Add a new teacher to Firebase Auth and Firestore
  Future<void> _addNewTeacher(String name, String teacherId, String email) async {
    final teacherIdDoc = await FirebaseFirestore.instance.collection('teachers').doc(teacherId).get();
    if (teacherIdDoc.exists) {
      _showToast("Teacher ID already exists", isError: true);
      throw Exception("Teacher ID already exists");
    }

    final emailQuery = await FirebaseFirestore.instance
        .collection('teachers')
        .where('email', isEqualTo: email)
        .limit(1)
        .get();
    if (emailQuery.docs.isNotEmpty) {
      _showToast("Email already in use", isError: true);
      throw Exception("Email already in use");
    }

    String password = _generateTempPassword(teacherId, name);
    final FirebaseAuth auth = FirebaseAuth.instance;
    final FirebaseFirestore firestore = FirebaseFirestore.instance;

    UserCredential userCredential = await auth.createUserWithEmailAndPassword(
      email: email,
      password: password,
    );

    await userCredential.user?.updateDisplayName(name);

    final teacherRef = firestore.collection('teachers').doc(teacherId);
    Map<String, dynamic> teacherData = {
      'uid': userCredential.user!.uid,
      'name': name,
      'teacher_id': teacherId,
      'email': email,
      'temp_password': password,
      'password_changed': false,
      'assigned_classes': selectedClasses,
      'created_at': FieldValue.serverTimestamp(),
      'updated_at': FieldValue.serverTimestamp(),
    };

    await teacherRef.set(teacherData);
    await auth.signOut();

    _showToast("Teacher Added: $name (ID: $teacherId)");
  }

  /// Update an existing teacher in Firestore
  Future<void> _updateTeacher(String name, String teacherId, String email) async {
    final FirebaseFirestore firestore = FirebaseFirestore.instance;
    final teacherDoc = await firestore.collection('teachers').doc(_currentTeacherId).get();
    if (!teacherDoc.exists) {
      _showToast("Teacher not found", isError: true);
      throw Exception("Teacher not found");
    }

    final teacherData = teacherDoc.data() as Map<String, dynamic>;
    final String oldEmail = teacherData['email'] ?? '';
    final String uid = teacherData['uid'] ?? '';

    if (email != oldEmail) {
      final emailQuery = await firestore
          .collection('teachers')
          .where('email', isEqualTo: email)
          .limit(1)
          .get();
      if (emailQuery.docs.isNotEmpty) {
        _showToast("Email already in use", isError: true);
        throw Exception("Email already in use");
      }
    }

    if (teacherId != _currentTeacherId) {
      final newTeacherIdDoc = await firestore.collection('teachers').doc(teacherId).get();
      if (newTeacherIdDoc.exists) {
        _showToast("Teacher ID already exists", isError: true);
        throw Exception("Teacher ID already exists");
      }

      final updatedData = {
        'uid': uid,
        'name': name,
        'teacher_id': teacherId,
        'email': email,
        'assigned_classes': selectedClasses,
        'updated_at': FieldValue.serverTimestamp(),
      };

      await firestore.collection('teachers').doc(teacherId).set({
        ...teacherData,
        ...updatedData,
      });
      await firestore.collection('teachers').doc(_currentTeacherId).delete();
    } else {
      await firestore.collection('teachers').doc(teacherId).update({
        'name': name,
        'email': email,
        'assigned_classes': selectedClasses,
        'updated_at': FieldValue.serverTimestamp(),
      });
    }

    if (uid.isNotEmpty && email == oldEmail) {
      try {
        final userList = await FirebaseAuth.instance.fetchSignInMethodsForEmail(email);
        if (userList.isNotEmpty) {
          // Note: Updating display name requires Admin SDK in production
        }
      } catch (e) {
        print("Unable to update auth display name: $e");
      }
    }

    _showToast("Teacher Updated: $name (ID: $teacherId)");
  }

  /// Delete a teacher from Firestore (Auth deletion requires Admin SDK)
  Future<void> _deleteTeacher(String teacherId, String email, String uid) async {
    try {
      bool confirmDelete = await _showDeleteConfirmationDialog(teacherId);
      if (!confirmDelete) return;

      _showLoadingDialog("Deleting teacher...");
      await FirebaseFirestore.instance.collection('teachers').doc(teacherId).delete();

      Navigator.of(context, rootNavigator: true).pop();
      _showToast("Teacher deleted successfully");

      // Note: Firebase Auth user deletion requires Admin SDK and is not implemented here
    } catch (e) {
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      _showToast("Error deleting teacher: ${e.toString()}", isError: true);
    }
  }

  /// Show loading dialog
  void _showLoadingDialog(String message) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.indigo),
                ),
                const SizedBox(height: 20),
                Text(
                  message,
                  style: const TextStyle(fontSize: 16),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Show delete confirmation dialog
  Future<bool> _showDeleteConfirmationDialog(String teacherId) async {
    return await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: Colors.red, size: 28),
              const SizedBox(width: 10),
              const Text("Confirm Deletion"),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "Are you sure you want to delete this teacher?",
                style: TextStyle(fontSize: 16),
              ),
              const SizedBox(height: 10),
              Text(
                "Teacher ID: $teacherId",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              const Text(
                "This action cannot be undone and will remove all associated data.",
                style: TextStyle(color: Colors.red, fontSize: 14),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text("CANCEL"),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red,
                foregroundColor: Colors.white,
              ),
              child: const Text("DELETE"),
            ),
          ],
        );
      },
    ) ?? false;
  }

  /// Tab for Adding a Teacher
  Widget _buildAddTeacherTab() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.grey.shade50, Colors.grey.shade100],
        ),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Card(
          elevation: 4,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _isEditing ? Icons.edit_note : Icons.person_add,
                          size: 28,
                          color: Colors.indigo,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _isEditing ? "Edit Teacher" : "Add New Teacher",
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: Colors.indigo,
                          ),
                        ),
                      ],
                    ),
                    if (_isEditing)
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.grey),
                        onPressed: _resetForm,
                        tooltip: "Cancel Editing",
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                const Divider(),
                const SizedBox(height: 20),
                Text(
                  "TEACHER DETAILS",
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.grey.shade700,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 15),
                TextFormField(
                  controller: nameController,
                  decoration: InputDecoration(
                    labelText: 'Teacher Name',
                    hintText: 'Enter full name',
                    prefixIcon: const Icon(Icons.person_outline, color: Colors.indigo),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Colors.indigo),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Colors.indigo, width: 2),
                    ),
                    filled: true,
                    fillColor: Colors.grey.shade50,
                  ),
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 15),
                TextFormField(
                  controller: teacherIdController,
                  decoration: InputDecoration(
                    labelText: 'Teacher ID',
                    hintText: 'Unique identifier',
                    prefixIcon: const Icon(Icons.badge_outlined, color: Colors.indigo),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Colors.indigo),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Colors.indigo, width: 2),
                    ),
                    filled: true,
                    fillColor: Colors.grey.shade50,
                    helperText: 'This will be used for login',
                    helperStyle: TextStyle(color: Colors.grey.shade600),
                  ),
                  textInputAction: TextInputAction.next,
                  enabled: !_isEditing,
                ),
                const SizedBox(height: 15),
                TextFormField(
                  controller: emailController,
                  decoration: InputDecoration(
                    labelText: 'Email Address',
                    hintText: 'example@school.com',
                    prefixIcon: const Icon(Icons.email_outlined, color: Colors.indigo),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Colors.indigo),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Colors.indigo, width: 2),
                    ),
                    filled: true,
                    fillColor: Colors.grey.shade50,
                    helperText: 'Used for login and password recovery',
                    helperStyle: TextStyle(color: Colors.grey.shade600),
                  ),
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 25),
                Row(
                  children: [
                    Icon(Icons.class_, color: Colors.grey.shade700),
                    const SizedBox(width: 10),
                    Text(
                      "ASSIGN CLASSES",
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Colors.grey.shade700,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                classNames.isEmpty
                    ? Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: const Center(
                    child: Column(
                      children: [
                        CircularProgressIndicator(
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.indigo),
                          strokeWidth: 3,
                        ),
                        SizedBox(height: 10),
                        Text(
                          "Loading available classes...",
                          style: TextStyle(color: Colors.indigo),
                        ),
                      ],
                    ),
                  ),
                )
                    : Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          "Select classes to assign to this teacher:",
                          style: TextStyle(
                            fontSize: 14,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ),
                      const Divider(height: 1),
                      Column(
                        children: classNames.map((className) {
                          return CheckboxListTile(
                            title: Text(
                              className,
                              style: const TextStyle(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            value: selectedClasses.contains(className),
                            activeColor: Colors.indigo,
                            checkColor: Colors.white,
                            onChanged: (bool? value) {
                              setState(() {
                                if (value == true) {
                                  if (!selectedClasses.contains(className)) {
                                    selectedClasses.add(className);
                                  }
                                } else {
                                  selectedClasses.remove(className);
                                }
                              });
                            },
                            secondary: CircleAvatar(
                              backgroundColor: Colors.indigo.withOpacity(0.1),
                              child: Text(
                                className.isNotEmpty ? className[0].toUpperCase() : "C",
                                style: const TextStyle(
                                  color: Colors.indigo,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 30),
                SizedBox(
                  width: double.infinity,
                  height: 55,
                  child: ElevatedButton(
                    onPressed: _isLoading ? null : _saveTeacher,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.indigo,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 2,
                    ),
                    child: _isLoading
                        ? const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        ),
                        SizedBox(width: 16),
                        Text(
                          'Processing...',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    )
                        : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _isEditing ? Icons.save : Icons.person_add,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _isEditing ? 'Save Changes' : 'Add Teacher',
                          style: const TextStyle(
                            fontSize: 16,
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
        ),
      ),
    );
  }

  /// Tab for Viewing Teachers with filtering capabilities
  Widget _buildViewTeachersTab() {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          decoration: BoxDecoration(
            color: Colors.white,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.05),
                blurRadius: 5,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "TEACHERS DIRECTORY",
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: Colors.indigo,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: searchController,
                decoration: InputDecoration(
                  hintText: 'Search by name or ID',
                  hintStyle: TextStyle(color: Colors.grey.shade400),
                  prefixIcon: Icon(Icons.search, color: Colors.grey.shade600),
                  suffixIcon: searchQuery.isNotEmpty
                      ? IconButton(
                    icon: Icon(Icons.clear, color: Colors.grey.shade600),
                    onPressed: () {
                      searchController.clear();
                      setState(() {
                        searchQuery = '';
                      });
                    },
                  )
                      : null,
                  filled: true,
                  fillColor: Colors.grey.shade100,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onChanged: (value) {
                  setState(() {
                    searchQuery = value.toLowerCase();
                  });
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: FirebaseFirestore.instance.collection('teachers').snapshots(),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(
                  child: CircularProgressIndicator(
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.indigo),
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
                        size: 64,
                        color: Colors.grey.shade400,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        "No teachers available",
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w500,
                          color: Colors.grey.shade600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        "Add teachers using the 'Add Teacher' tab",
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ],
                  ),
                );
              }

              final teachers = snapshot.data!.docs;
              final filteredTeachers = teachers.where((doc) {
                if (searchQuery.isEmpty) return true;
                try {
                  final data = doc.data() as Map<String, dynamic>;
                  final name = (data['name'] ?? '').toString().toLowerCase();
                  final id = (data['teacher_id'] ?? '').toString().toLowerCase();
                  return name.contains(searchQuery) || id.contains(searchQuery);
                } catch (e) {
                  return false;
                }
              }).toList();

              if (filteredTeachers.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.search_off,
                        size: 64,
                        color: Colors.grey.shade400,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        "No results found",
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w500,
                          color: Colors.grey.shade600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        "Try a different search term",
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ],
                  ),
                );
              }

              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 80),
                itemCount: filteredTeachers.length,
                itemBuilder: (context, index) {
                  try {
                    final teacherData = filteredTeachers[index].data() as Map<String, dynamic>;
                    final String teacherId = teacherData['teacher_id'] ?? 'Unknown';
                    final String teacherName = teacherData['name'] ?? 'Unknown';
                    final String email = teacherData['email'] ?? 'Not specified';
                    final String uid = teacherData['uid'] ?? '';
                    final bool hasTemporaryPassword = teacherData.containsKey('temp_password') &&
                        !teacherData['password_changed'];
                    final List<String> assignedClasses =
                    List<String>.from(teacherData['assigned_classes'] as List<dynamic>? ?? []);

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      elevation: 2,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            decoration: BoxDecoration(
                              color: Colors.indigo.shade50,
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(12),
                                topRight: Radius.circular(12),
                              ),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 24,
                                  backgroundColor: Colors.indigo.shade100,
                                  child: Text(
                                    teacherName.isNotEmpty ? teacherName[0].toUpperCase() : "?",
                                    style: const TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.indigo,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        teacherName,
                                        style: const TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.bold,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Row(
                                        children: [
                                          Icon(
                                            Icons.badge_outlined,
                                            size: 14,
                                            color: Colors.grey.shade700,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            teacherId,
                                            style: TextStyle(
                                              fontSize: 14,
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
                                      icon: const Icon(Icons.edit, color: Colors.indigo),
                                      onPressed: () {
                                        _setFormForEditing(teacherData);
                                      },
                                      tooltip: 'Edit Teacher',
                                      style: IconButton.styleFrom(
                                        backgroundColor: Colors.indigo.withOpacity(0.1),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    IconButton(
                                      icon: const Icon(Icons.delete, color: Colors.red),
                                      onPressed: () {
                                        _deleteTeacher(teacherId, email, uid);
                                      },
                                      tooltip: 'Delete Teacher',
                                      style: IconButton.styleFrom(
                                        backgroundColor: Colors.red.withOpacity(0.1),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.blue.shade50,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Icon(
                                        Icons.email_outlined,
                                        size: 20,
                                        color: Colors.blue.shade700,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            "Email Address",
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey.shade600,
                                            ),
                                          ),
                                          Text(
                                            email,
                                            style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.purple.shade50,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Icon(
                                        Icons.class_outlined,
                                        size: 20,
                                        color: Colors.purple.shade700,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            "Assigned Classes",
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey.shade600,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          assignedClasses.isEmpty
                                              ? Text(
                                            "No classes assigned",
                                            style: TextStyle(
                                              fontStyle: FontStyle.italic,
                                              color: Colors.grey.shade500,
                                            ),
                                          )
                                              : Wrap(
                                            spacing: 8,
                                            runSpacing: 8,
                                            children: assignedClasses.map((className) {
                                              return Container(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 6,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: Colors.purple.shade100,
                                                  borderRadius: BorderRadius.circular(30),
                                                ),
                                                child: Text(
                                                  className,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w500,
                                                    color: Colors.purple.shade800,
                                                  ),
                                                ),
                                              );
                                            }).toList(),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                if (hasTemporaryPassword) ...[
                                  const SizedBox(height: 16),
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: Colors.amber.shade50,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: Colors.amber.shade200),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: Colors.amber.shade100,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Icon(
                                            Icons.vpn_key_outlined,
                                            size: 20,
                                            color: Colors.amber.shade800,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                "Temporary Password",
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: Colors.grey.shade600,
                                                ),
                                              ),
                                              Row(
                                                children: [
                                                  Text(
                                                    teacherData['temp_password'] ?? 'Unknown',
                                                    style: const TextStyle(
                                                      fontSize: 15,
                                                      fontWeight: FontWeight.w500,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Tooltip(
                                                    message: "Password not yet changed by teacher",
                                                    child: Icon(
                                                      Icons.info_outline,
                                                      size: 16,
                                                      color: Colors.amber.shade700,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.green.shade50,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Icon(
                                        Icons.verified_user_outlined,
                                        size: 20,
                                        color: Colors.green.shade700,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            "Account Status",
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey.shade600,
                                            ),
                                          ),
                                          Row(
                                            children: [
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 3,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: hasTemporaryPassword
                                                      ? Colors.amber.shade100
                                                      : Colors.green.shade100,
                                                  borderRadius: BorderRadius.circular(30),
                                                ),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      hasTemporaryPassword
                                                          ? Icons.hourglass_bottom_outlined
                                                          : Icons.check_circle_outline,
                                                      size: 14,
                                                      color: hasTemporaryPassword
                                                          ? Colors.amber.shade800
                                                          : Colors.green.shade800,
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      hasTemporaryPassword
                                                          ? "Awaiting First Login"
                                                          : "Account Active",
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        fontWeight: FontWeight.w500,
                                                        color: hasTemporaryPassword
                                                            ? Colors.amber.shade800
                                                            : Colors.green.shade800,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  } catch (e) {
                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      color: Colors.red.shade50,
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Row(
                          children: [
                            Icon(Icons.error_outline, color: Colors.red.shade700),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                "Error displaying teacher data: ${e.toString()}",
                                style: TextStyle(color: Colors.red.shade700),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                },
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          "Teacher Management",
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: const Color(0xFF3F51B5),
        foregroundColor: Colors.white,
        elevation: 0,
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.white,
          indicatorWeight: 3,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: const [
            Tab(
              icon: Icon(Icons.person_add),
              text: "Add Teacher",
            ),
            Tab(
              icon: Icon(Icons.people),
              text: "View Teachers",
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildAddTeacherTab(),
          _buildViewTeachersTab(),
        ],
      ),
      floatingActionButton: _tabController.index == 1
          ? FloatingActionButton(
        onPressed: () {
          _tabController.animateTo(0);
        },
        backgroundColor: const Color(0xFF3F51B5),
        child: const Icon(Icons.add),
      )
          : null,
    );
  }
}