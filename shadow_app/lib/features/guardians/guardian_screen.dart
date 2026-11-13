import 'package:flutter/material.dart';

import '../../core/widgets/shell_app_bar.dart';
import '../../data/database/database_helper.dart';
import '../../data/models/emergency_contact.dart';
import '../../data/models/user.dart';
import '../sos/guardian_alert_service.dart';

class GuardianScreen extends StatefulWidget {
  const GuardianScreen({super.key});

  @override
  State<GuardianScreen> createState() => _GuardianScreenState();
}

class _GuardianScreenState extends State<GuardianScreen> {
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  List<User> _guardians = [];
  List<EmergencyContact> _emergency = [];
  bool _also112 = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = DatabaseHelper.instance;
    final guardians = await db.getAllUsers();
    final emergency = await db.getAllEmergencyContacts();
    final also112 = await GuardianAlertService.instance.alsoText112;
    if (!mounted) return;
    setState(() {
      _guardians = guardians;
      _emergency = emergency;
      _also112 = also112;
      _loading = false;
    });
  }

  Future<void> _setAlso112(bool enabled) async {
    setState(() => _also112 = enabled);
    await GuardianAlertService.instance.setText112(enabled);
  }

  Future<void> _addGuardian() async {
    final name = _nameController.text.trim();
    final phone = _phoneController.text.trim();
    if (name.isEmpty || phone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Name and phone number are required.')),
      );
      return;
    }

    await DatabaseHelper.instance.insertUser(
      User(
        name: name,
        phone: phone,
        email: _emailController.text.trim().isEmpty
            ? null
            : _emailController.text.trim(),
      ),
    );

    _nameController.clear();
    _phoneController.clear();
    _emailController.clear();
    await _load();
  }

  Future<void> _deleteGuardian(int id) async {
    await DatabaseHelper.instance.deleteUser(id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const ShellAppBar(
        title: 'Guardian Contacts',
        subtitle: 'People who receive your SOS alerts',
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Keep emergency contacts here. They are stored locally and '
                  'available offline for SOS notifications.',
                  style: TextStyle(color: Colors.grey),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Add guardian',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _nameController,
                          decoration: const InputDecoration(
                            labelText: 'Name',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _phoneController,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            labelText: 'Phone',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(
                            labelText: 'Email (optional)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _addGuardian,
                            icon: const Icon(Icons.person_add),
                            label: const Text('Add guardian'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (_guardians.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: Text('No guardians added yet.')),
                  )
                else
                  ..._guardians.map(
                    (g) => Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          child: Text(
                            g.name.isNotEmpty ? g.name[0].toUpperCase() : '?',
                          ),
                        ),
                        title: Text(g.name),
                        subtitle: Text(
                          [
                            g.phone,
                            g.email,
                          ].where((e) => e != null).join(' · '),
                        ),
                        trailing: IconButton(
                          icon: const Icon(
                            Icons.delete_outline,
                            color: Colors.red,
                          ),
                          onPressed: () => _deleteGuardian(g.id!),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
                const Text(
                  'Emergency help numbers',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                const SizedBox(height: 8),
                ..._emergency.map(
                  (c) => Card(
                    margin: const EdgeInsets.only(bottom: 4),
                    child: ListTile(
                      dense: true,
                      leading: const Icon(
                        Icons.emergency_outlined,
                        color: Colors.red,
                      ),
                      title: Text(c.name),
                      subtitle: Text(c.phone),
                      trailing: IconButton(
                        icon: const Icon(Icons.phone_outlined),
                        onPressed: () =>
                            GuardianAlertService.instance.gateway.dial(c.phone),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  title: const Text('Also text 112 on SOS'),
                  subtitle: const Text(
                    'Send the SOS message to the unified emergency number too.',
                  ),
                  value: _also112,
                  onChanged: _setAlso112,
                ),
              ],
            ),
    );
  }
}
