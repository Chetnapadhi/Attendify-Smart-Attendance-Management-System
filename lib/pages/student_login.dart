// student_login_page.dart
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';

class StudentLoginPage extends StatefulWidget {
  const StudentLoginPage({Key? key}) : super(key: key);

  @override
  State<StudentLoginPage> createState() => _StudentLoginPageState();
}

class _StudentLoginPageState extends State<StudentLoginPage> with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _rollNoController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;
  String _errorMessage = '';
  final _secureStorage = const FlutterSecureStorage();
  String? _studentEmail;
  final DeviceInfoPlugin _deviceInfo = DeviceInfoPlugin();
  final ImagePicker _picker = ImagePicker();

  // Animation controllers
  late AnimationController _animationController;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _scaleAnimation;

  // Password visibility toggle
  bool _passwordVisible = false;

  @override
  void initState() {
    super.initState();
    _checkSavedCredentials();

    // Initialize animations
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 1200),
      vsync: this,
    );

    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: const Interval(0.2, 0.8, curve: Curves.easeOut),
      ),
    );

    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.3),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: const Interval(0.1, 0.7, curve: Curves.easeOutCubic),
      ),
    );

    _scaleAnimation = Tween<double>(begin: 0.8, end: 1.0).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: const Interval(0.2, 0.8, curve: Curves.easeOut),
      ),
    );

    _animationController.forward();
  }

  Future<void> _checkSavedCredentials() async {
    try {
      final savedRollNo = await _secureStorage.read(key: 'student_roll_no');
      if (savedRollNo != null) {
        _rollNoController.text = savedRollNo;
      }
    } catch (e) {
      debugPrint('Error reading saved credentials: $e');
    }
  }

  @override
  void dispose() {
    _rollNoController.dispose();
    _passwordController.dispose();
    _animationController.dispose();
    super.dispose();
  }

  Future<String> _getDeviceUniqueId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      String? deviceId = prefs.getString('device_unique_id');
      if (deviceId == null) {
        deviceId = const Uuid().v4();
        await prefs.setString('device_unique_id', deviceId);
      }

      String deviceFingerprint = deviceId;
      if (Theme.of(context).platform == TargetPlatform.android) {
        AndroidDeviceInfo androidInfo = await _deviceInfo.androidInfo;
        deviceFingerprint += androidInfo.id + androidInfo.model;
      } else if (Theme.of(context).platform == TargetPlatform.iOS) {
        IosDeviceInfo iosInfo = await _deviceInfo.iosInfo;
        deviceFingerprint += iosInfo.identifierForVendor ?? '';
      }

      return deviceFingerprint;
    } catch (e) {
      debugPrint('Error getting device fingerprint: $e');
      return const Uuid().v4();
    }
  }

  Future<void> _login() async {
    if (_formKey.currentState!.validate()) {
      setState(() {
        _isLoading = true;
        _errorMessage = '';
      });

      try {
        final rollNo = _rollNoController.text.trim();
        final password = _passwordController.text;
        final currentDeviceId = await _getDeviceUniqueId();

        final studentSnapshot = await FirebaseFirestore.instance
            .collection('students')
            .doc(rollNo)
            .get();

        if (!studentSnapshot.exists) {
          setState(() {
            _errorMessage = 'Student not found';
            _isLoading = false;
          });
          return;
        }

        final studentData = studentSnapshot.data();
        if (studentData == null) {
          setState(() {
            _errorMessage = 'Invalid student data';
            _isLoading = false;
          });
          return;
        }

        final email = studentData['email'] as String?;
        final storedDeviceId = studentData['device_id'] as String?;
        final isFirstLogin = studentData['first_login'] as bool? ?? true;

        if (email == null) {
          setState(() {
            _errorMessage = 'Student email not found';
            _isLoading = false;
          });
          return;
        }
        _studentEmail = email;

        if (!isFirstLogin) {
          if (storedDeviceId == null || storedDeviceId != currentDeviceId) {
            setState(() {
              _errorMessage =
              'This account can only be accessed from the registered device. Please contact administrator.';
              _isLoading = false;
            });
            return;
          }
        }

        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email,
          password: password,
        );

        final Map<String, dynamic> updates = {
          'last_login': FieldValue.serverTimestamp(),
          'updated_at': FieldValue.serverTimestamp(),
        };

        if (isFirstLogin) {
          final pickedImage = await _picker.pickImage(
            source: ImageSource.camera,
            imageQuality: 70,
          );

          if (pickedImage == null) {
            setState(() {
              _errorMessage = 'Image capture is required on first login';
              _isLoading = false;
            });
            return;
          }

          final imageUrl = await _uploadImageToCloudinary(pickedImage);
          if (imageUrl == null) {
            setState(() {
              _errorMessage = 'Failed to upload image';
              _isLoading = false;
            });
            return;
          }

          updates.addAll({
            'device_id': currentDeviceId,
            'first_login': false,
            'device_registered_at': FieldValue.serverTimestamp(),
            'image_url': imageUrl,
            'image_uploaded_at': FieldValue.serverTimestamp(),
          });
        }

        await FirebaseFirestore.instance
            .collection('students')
            .doc(rollNo)
            .update(updates);

        await _secureStorage.write(key: 'student_roll_no', value: rollNo);

        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('is_logged_in', true);

        if (!mounted) return;
        Navigator.pushReplacementNamed(context, '/student_home');
      } catch (e) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Login failed: $e';
        });
      }
    }
  }

  Future<String?> _uploadImageToCloudinary(XFile imageFile) async {
    const cloudName = 'dmo1bbxn1';
    const uploadPreset = 'attendify';

    final uri = Uri.parse('https://api.cloudinary.com/v1_1/$cloudName/image/upload');
    final request = http.MultipartRequest('POST', uri)
      ..fields['upload_preset'] = uploadPreset
      ..fields['folder'] = 'student_faces'
      ..fields['public_id'] = 'student_${_rollNoController.text.trim()}'
      ..files.add(await http.MultipartFile.fromPath('file', imageFile.path));

    try {
      final response = await request.send();
      if (response.statusCode == 200) {
        final resStr = await response.stream.bytesToString();
        final data = jsonDecode(resStr);
        return data['secure_url'];
      } else {
        debugPrint('Cloudinary upload failed: ${response.statusCode}');
      }
    } catch (e) {
      debugPrint('Error uploading to Cloudinary: $e');
    }
    return null;
  }

  Future<void> _sendPasswordResetEmail() async {
    setState(() {
      _isLoading = true;
      _errorMessage = '';
    });

    try {
      final rollNo = _rollNoController.text.trim();
      if (rollNo.isEmpty) {
        setState(() {
          _errorMessage = 'Please enter your roll number first';
          _isLoading = false;
        });
        return;
      }

      final studentDocRef =
      FirebaseFirestore.instance.collection('students').doc(rollNo);
      final studentSnapshot = await studentDocRef.get();

      if (!studentSnapshot.exists) {
        setState(() {
          _errorMessage = 'Student not found';
          _isLoading = false;
        });
        return;
      }

      final studentData = studentSnapshot.data()!;
      final email = studentData['email'] as String?;
      if (email == null) {
        setState(() {
          _errorMessage = 'Student email not found';
          _isLoading = false;
        });
        return;
      }

      int resetCount = studentData['password_reset_count'] as int? ?? 0;
      if (resetCount >= 2) {
        setState(() {
          _isLoading = false;
        });
        _showContactAdminDialog();
        return;
      }

      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);

      await studentDocRef.update({
        'password_reset_count': resetCount + 1,
        'last_password_reset': FieldValue.serverTimestamp(),
      });

      Fluttertoast.showToast(
        msg: "Password reset email sent to $email",
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        timeInSecForIosWeb: 3,
        backgroundColor: Colors.green,
        textColor: Colors.white,
        fontSize: 16.0,
      );

      setState(() {
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _isLoading = false;
        if (e is FirebaseAuthException) {
          _errorMessage = 'Error: ${e.message}';
        } else {
          _errorMessage = 'An error occurred: $e';
        }
      });
      Fluttertoast.showToast(
        msg: "Failed to send password reset email",
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        timeInSecForIosWeb: 3,
        backgroundColor: Colors.red,
        textColor: Colors.white,
        fontSize: 16.0,
      );
    }
  }

  void _showContactAdminDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Password Reset Limit Reached',
          style: TextStyle(color: Color(0xFF3F51B5), fontWeight: FontWeight.bold),
        ),
        content: const Text(
            'You have reached the maximum number of password resets allowed. Please contact the administrator for assistance.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF3F51B5),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () {
              Navigator.pop(context);
              Fluttertoast.showToast(
                msg: "Contact admin at admin@school.edu",
                toastLength: Toast.LENGTH_LONG,
                gravity: ToastGravity.BOTTOM,
                timeInSecForIosWeb: 3,
                backgroundColor: Colors.blue,
                textColor: Colors.white,
                fontSize: 16.0,
              );
            },
            child: const Text('Contact Admin', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Get the theme colors from the main theme
    final theme = Theme.of(context);
    final primaryColor = theme.colorScheme.primary;
    final secondaryColor = theme.colorScheme.secondary;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              const Color(0xFF3F51B5).withOpacity(0.8),
              const Color(0xFF5C6BC0).withOpacity(0.9),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              // Decorative elements
              Positioned(
                top: -50,
                right: -50,
                child: Container(
                  width: 200,
                  height: 200,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withOpacity(0.1),
                  ),
                ),
              ),
              Positioned(
                bottom: -80,
                left: -80,
                child: Container(
                  width: 220,
                  height: 220,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withOpacity(0.15),
                  ),
                ),
              ),

              // App bar with back button
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_ios, color: Colors.white),
                        onPressed: () {
                          Navigator.pop(context);
                        },
                      ),
                      const Expanded(
                        child: Text(
                          'Student Login',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ),
                      // Balance the layout with an empty container
                      const SizedBox(width: 48),
                    ],
                  ),
                ),
              ),

              // Main content with animations
              Center(
                child: FadeTransition(
                  opacity: _fadeAnimation,
                  child: SlideTransition(
                    position: _slideAnimation,
                    child: ScaleTransition(
                      scale: _scaleAnimation,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(height: 70), // Space for app bar

                            // Logo and app name
                            Hero(
                              tag: 'app_logo',
                              child: Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withOpacity(0.2),
                                      blurRadius: 12,
                                      spreadRadius: 2,
                                    ),
                                  ],
                                ),
                                child: const Icon(
                                  Icons.school,
                                  size: 60,
                                  color: Color(0xFF3F51B5),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            const Text(
                              "ATTENDIFY",
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 28,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 2,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.2),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Text(
                                "Student Portal",
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(height: 35),

                            // Login Card
                            Container(
                              padding: const EdgeInsets.all(24),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.1),
                                    blurRadius: 20,
                                    spreadRadius: 2,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: Form(
                                key: _formKey,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      "Welcome Back",
                                      style: TextStyle(
                                        fontSize: 24,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF3F51B5),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    const Text(
                                      "Login to continue your learning journey",
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: Colors.grey,
                                      ),
                                    ),
                                    const SizedBox(height: 24),

                                    // Roll Number field
                                    TextFormField(
                                      controller: _rollNoController,
                                      style: const TextStyle(color: Colors.black87),
                                      decoration: InputDecoration(
                                        labelText: 'Roll Number',
                                        hintText: 'Enter your roll number',
                                        labelStyle: const TextStyle(color: Color(0xFF3F51B5)),
                                        prefixIcon: const Icon(Icons.badge, color: Color(0xFF3F51B5)),
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(12),
                                          borderSide: const BorderSide(color: Color(0xFF3F51B5)),
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(12),
                                          borderSide: BorderSide(color: Colors.grey.shade300),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(12),
                                          borderSide: const BorderSide(color: Color(0xFF3F51B5), width: 2),
                                        ),
                                        filled: true,
                                        fillColor: Colors.grey.shade50,
                                        contentPadding: const EdgeInsets.symmetric(vertical: 16),
                                      ),
                                      validator: (value) {
                                        if (value == null || value.isEmpty) {
                                          return 'Please enter your roll number';
                                        }
                                        return null;
                                      },
                                    ),
                                    const SizedBox(height: 16),

                                    // Password field with visibility toggle
                                    TextFormField(
                                      controller: _passwordController,
                                      obscureText: !_passwordVisible,
                                      style: const TextStyle(color: Colors.black87),
                                      decoration: InputDecoration(
                                        labelText: 'Password',
                                        hintText: 'Enter your password',
                                        labelStyle: const TextStyle(color: Color(0xFF3F51B5)),
                                        prefixIcon: const Icon(Icons.lock, color: Color(0xFF3F51B5)),
                                        suffixIcon: IconButton(
                                          icon: Icon(
                                            _passwordVisible ? Icons.visibility_off : Icons.visibility,
                                            color: const Color(0xFF3F51B5),
                                          ),
                                          onPressed: () {
                                            setState(() {
                                              _passwordVisible = !_passwordVisible;
                                            });
                                          },
                                        ),
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(12),
                                          borderSide: const BorderSide(color: Color(0xFF3F51B5)),
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(12),
                                          borderSide: BorderSide(color: Colors.grey.shade300),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(12),
                                          borderSide: const BorderSide(color: Color(0xFF3F51B5), width: 2),
                                        ),
                                        filled: true,
                                        fillColor: Colors.grey.shade50,
                                        contentPadding: const EdgeInsets.symmetric(vertical: 16),
                                      ),
                                      validator: (value) {
                                        if (value == null || value.isEmpty) {
                                          return 'Please enter your password';
                                        }
                                        return null;
                                      },
                                    ),
                                    const SizedBox(height: 8),

                                    // Forgot password
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: TextButton(
                                        onPressed: _isLoading ? null : _sendPasswordResetEmail,
                                        style: TextButton.styleFrom(
                                          foregroundColor: const Color(0xFF3F51B5),
                                          padding: EdgeInsets.zero,
                                          minimumSize: const Size(50, 30),
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        child: const Text(
                                          'Change Password',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),

                                    // Error message
                                    if (_errorMessage.isNotEmpty)
                                      Container(
                                        margin: const EdgeInsets.only(top: 16),
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: Colors.red.shade50,
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: Colors.red.shade200),
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(Icons.error_outline, color: Colors.red, size: 20),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                _errorMessage,
                                                style: TextStyle(
                                                  color: Colors.red.shade700,
                                                  fontSize: 13,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),

                                    const SizedBox(height: 24),

                                    // Login button
                                    SizedBox(
                                      width: double.infinity,
                                      height: 56,
                                      child: ElevatedButton(
                                        onPressed: _isLoading ? null : _login,
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: const Color(0xFF3F51B5),
                                          foregroundColor: Colors.white,
                                          elevation: 3,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(12),
                                          ),
                                          padding: const EdgeInsets.symmetric(vertical: 12),
                                        ),
                                        child: _isLoading
                                            ? const SizedBox(
                                          width: 24,
                                          height: 24,
                                          child: CircularProgressIndicator(
                                            color: Colors.white,
                                            strokeWidth: 2.5,
                                          ),
                                        )
                                            : Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            const Text(
                                              'Login',
                                              style: TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.bold,
                                                letterSpacing: 1,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Icon(
                                              Icons.arrow_forward,
                                              color: Colors.white.withOpacity(0.9),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),

                            const SizedBox(height: 20),

                            // Features highlight
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _buildFeatureChip('QR Attendance', Icons.qr_code),
                                const SizedBox(width: 8),
                                _buildFeatureChip('Analytics', Icons.bar_chart),
                              ],
                            ),

                            const SizedBox(height: 30),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Helper method to build feature chips
  Widget _buildFeatureChip(String label, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.2),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 16),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w500,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}