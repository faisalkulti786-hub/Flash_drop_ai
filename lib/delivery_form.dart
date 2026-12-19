import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'app_theme.dart';

class DeliveryDetails {
  const DeliveryDetails(
    this.name,
    this.phone,
    this.address,
    this.instructions,
    this.latitude,
    this.longitude,
    this.payment, {
    this.deliveryLabel,
  });

  final String name, phone, address, instructions, payment;
  final double? latitude, longitude;
  final String? deliveryLabel;
}

class DeliveryForm extends StatefulWidget {
  const DeliveryForm({
    super.key,
    this.pilotMode = false,
    this.allowRazorpayTest = false,
    this.initialName = '',
    this.initialPhone = '',
    this.initialAddress = '',
    this.initialInstructions = '',
  });

  final bool pilotMode;
  final bool allowRazorpayTest;
  final String initialName;
  final String initialPhone;
  final String initialAddress;
  final String initialInstructions;

  @override
  State<DeliveryForm> createState() => _DeliveryFormState();
}

class _DeliveryFormState extends State<DeliveryForm> {
  final GlobalKey<FormState> form = GlobalKey<FormState>();
  late final TextEditingController name;
  late final TextEditingController phone;
  late final TextEditingController address;
  late final TextEditingController instructions;

  double? latitude;
  double? longitude;
  double? accuracyMeters;
  String? selectedLabel;
  String payment = 'Cash on delivery';
  bool locating = false;
  bool saveAddress = false;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    name = TextEditingController(text: widget.initialName);
    phone = TextEditingController(text: widget.initialPhone);
    address = TextEditingController(text: widget.initialAddress);
    instructions = TextEditingController(text: widget.initialInstructions);
    if (widget.pilotMode && FirebaseAuth.instance.currentUser != null) {
      loadProfile();
    }
  }

  Future<void> loadProfile() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('customer_profiles')
          .doc(user.uid)
          .get();
      final profile = readMap(snapshot.data());
      if (!mounted || profile.isEmpty) return;
      if (name.text.isEmpty) name.text = readString(profile['name']);
      if (phone.text.isEmpty) phone.text = readString(profile['phone']);
    } on FirebaseException {
      // Manual entry remains available.
    }
  }

  Future<void> continueToReview() async {
    if (!(form.currentState?.validate() ?? false) || saving) return;
    final user = widget.pilotMode ? FirebaseAuth.instance.currentUser : null;
    if (widget.pilotMode && saveAddress && user != null) {
      setState(() => saving = true);
      try {
        await FirebaseFirestore.instance
            .collection('customer_profiles')
            .doc(user.uid)
            .collection('addresses')
            .doc('last_delivery')
            .set({
              'label': 'Last delivery',
              'address': address.text.trim(),
              'instructions': instructions.text.trim(),
              'updatedAt': FieldValue.serverTimestamp(),
            });
      } on FirebaseException {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Could not save the address. Please check your connection and try again.',
              ),
            ),
          );
          setState(() => saving = false);
        }
        return;
      }
    }
    if (!mounted) return;
    Navigator.pop(
      context,
      DeliveryDetails(
        name.text.trim(),
        phone.text.trim(),
        address.text.trim(),
        instructions.text.trim(),
        latitude,
        longitude,
        payment,
        deliveryLabel: selectedLabel ?? (saveAddress ? 'Last delivery' : null),
      ),
    );
  }

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    address.dispose();
    instructions.dispose();
    super.dispose();
  }

  Future<void> locate() async {
    if (locating) return;
    setState(() => locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw Exception('Location services are turned off.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw Exception(
          'Location permission was not granted. You can still enter your address.',
        );
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      if (mounted) {
        setState(() {
          latitude = position.latitude;
          longitude = position.longitude;
          accuracyMeters = position.accuracy.isFinite
              ? position.accuracy
              : null;
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not get your location. Check permissions or enter your address.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => locating = false);
    }
  }

  String _formatCoords() {
    if (latitude == null || longitude == null) return '';
    final coords =
        '${latitude!.toStringAsFixed(4)}, ${longitude!.toStringAsFixed(4)}';
    if (accuracyMeters != null && accuracyMeters! > 0) {
      return '$coords · ±${accuracyMeters!.round()} m';
    }
    return coords;
  }

  @override
  Widget build(BuildContext context) {
    final currentUser = widget.pilotMode
        ? FirebaseAuth.instance.currentUser
        : null;

    return Scaffold(
      appBar: AppBar(title: const Text('Delivery details')),
      body: SafeArea(
        child: Form(
          key: form,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text(
                'Where should your order go?',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 7),
              const Text(
                'Enter a complete address. Device location is optional.',
                style: TextStyle(color: AppColors.textMuted),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: AppColors.limeMuted,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.lime.withValues(alpha: 0.35),
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.bolt_rounded,
                      size: 18,
                      color: AppColors.lime,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Exact fee & ETA calculated at review',
                        style: TextStyle(
                          color: AppColors.lime,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              if (currentUser != null)
                StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection('customer_profiles')
                      .doc(currentUser.uid)
                      .collection('addresses')
                      .limit(20)
                      .snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.hasError ||
                        !snapshot.hasData ||
                        snapshot.data!.docs.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Saved addresses',
                            style: TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: snapshot.data!.docs.map((doc) {
                              final data = readMap(doc.data());
                              final label = readString(
                                data['label'],
                                'Saved',
                              );
                              final savedAddr = readString(data['address']);
                              final savedNotes = readString(
                                data['instructions'],
                              );
                              return ActionChip(
                                avatar: const Icon(
                                  Icons.location_on_outlined,
                                  size: 16,
                                  color: AppColors.lime,
                                ),
                                label: Text(label),
                                onPressed: () {
                                  setState(() {
                                    selectedLabel = label;
                                    address.text = savedAddr;
                                    instructions.text = savedNotes;
                                  });
                                },
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              TextFormField(
                controller: name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Recipient name',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => v == null || v.trim().length < 2
                    ? 'Enter a recipient name.'
                    : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone number',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    (v ?? '').replaceAll(RegExp(r'[^0-9]'), '').length < 10
                    ? 'Enter a valid phone number.'
                    : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: address,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Full delivery address',
                  hintText: 'House, street, area, city and PIN',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => v == null || v.trim().length < 12
                    ? 'Enter your full delivery address.'
                    : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: instructions,
                maxLength: 300,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Delivery instructions (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              if (widget.pilotMode)
                CheckboxListTile(
                  value: saveAddress,
                  onChanged: saving
                      ? null
                      : (value) => setState(() => saveAddress = value ?? false),
                  title: const Text('Save as Last delivery address'),
                  subtitle: const Text(
                    'Only updates your Last delivery shortcut when checked.',
                  ),
                  contentPadding: EdgeInsets.zero,
                ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: locating ? null : locate,
                icon: Icon(
                  latitude == null
                      ? Icons.my_location_rounded
                      : Icons.check_circle_outline_rounded,
                  color: latitude == null ? AppColors.textPrimary : AppColors.lime,
                ),
                label: Text(
                  locating
                      ? 'Getting location…'
                      : latitude == null
                      ? 'Use current location'
                      : 'Location attached',
                ),
              ),
              if (latitude != null && longitude != null) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: StatusPill(
                    label: _formatCoords(),
                    color: AppColors.emerald,
                    icon: Icons.gps_fixed_rounded,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Coordinates attached. Please still enter your full address.',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                ),
              ],
              const SizedBox(height: 22),
              const Text(
                'Payment preference',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              RadioGroup<String>(
                groupValue: payment,
                onChanged: (v) {
                  if (v != null) setState(() => payment = v);
                },
                child: Column(
                  children: [
                    const RadioListTile(
                      value: 'Cash on delivery',
                      title: Text('Cash on delivery'),
                    ),
                    if (widget.pilotMode)
                      const RadioListTile(
                        value: 'Demo online payment',
                        title: Text('Online payment (demo only)'),
                      ),
                    if (widget.allowRazorpayTest)
                      const RadioListTile(
                        value: 'Razorpay test',
                        title: Text('Razorpay (test mode)'),
                      ),
                  ],
                ),
              ),
              Text(
                widget.pilotMode
                    ? 'Demo only: payment and delivery are simulated. No money is collected.'
                    : 'Payment and delivery are not active yet. This form is used for checkout preview only.',
                style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: saving ? null : continueToReview,
                child: Text(saving ? 'Saving…' : 'Continue to review'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
