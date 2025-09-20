// device_id_change_page.dart
import 'package:flutter/material.dart';

class DeviceIdChangePage extends StatefulWidget {
  const DeviceIdChangePage({super.key});

  @override
  State<DeviceIdChangePage> createState() => _DeviceIdChangePageState();
}

class _DeviceIdChangePageState extends State<DeviceIdChangePage> {
  final TextEditingController _studentIdController = TextEditingController();
  bool isProcessing = false;
  String statusMessage = "";

  Future<void> _resetFirstLogin() async {
    final studentId = _studentIdController.text.trim();

    if (studentId.isEmpty) {
      setState(() {
        statusMessage = "Please enter a valid Student ID.";
      });
      return;
    }

    setState(() {
      isProcessing = true;
      statusMessage = "";
    });

    try {
      // Replace this with your backend/database logic
      // Example: await FirebaseFirestore.instance.collection('students').doc(studentId).update({'firstLogin': true});

      await Future.delayed(const Duration(seconds: 2)); // Simulate delay

      setState(() {
        statusMessage = "Successfully reset device access for student ID: $studentId";
      });
    } catch (e) {
      setState(() {
        statusMessage = "Error: Could not update. ${e.toString()}";
      });
    } finally {
      setState(() {
        isProcessing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Reset Student Device Access")),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            const Text(
              "Enter the Student ID to allow login from a new device.",
              style: TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _studentIdController,
              decoration: const InputDecoration(
                labelText: "Student ID",
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: isProcessing ? null : _resetFirstLogin,
              icon: const Icon(Icons.refresh),
              label: const Text("Reset First Login"),
            ),
            const SizedBox(height: 20),
            Text(
              statusMessage,
              style: TextStyle(color: statusMessage.contains("Success") ? Colors.green : Colors.red),
            )
          ],
        ),
      ),
    );
  }
}
