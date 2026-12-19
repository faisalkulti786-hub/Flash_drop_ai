import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class DeliveryDetails {
  const DeliveryDetails(
    this.name,
    this.phone,
    this.address,
    this.instructions,
    this.latitude,
    this.longitude,
    this.payment,
  );
  final String name, phone, address, instructions, payment;
  final double? latitude, longitude;
}

class DeliveryForm extends StatefulWidget {
  const DeliveryForm({
    super.key,
    this.pilotMode = false,
    this.allowRazorpayTest = false,
  });
  final bool pilotMode;
  final bool allowRazorpayTest;
  @override
  State<DeliveryForm> createState() => _DeliveryFormState();
}

class _DeliveryFormState extends State<DeliveryForm> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(),
      phone = TextEditingController(),
      address = TextEditingController(),
      instructions = TextEditingController();
  double? latitude, longitude;
  String payment = 'Cash on delivery';
  bool locating = false;
  bool saveAddress = true;
  bool saving = false;

  Future<void> continueToReview() async {
    if (!form.currentState!.validate() || saving) return;
    if (widget.pilotMode &&
        saveAddress &&
        FirebaseAuth.instance.currentUser != null) {
      setState(() => saving = true);
      try {
        await FirebaseFirestore.instance
            .collection('customer_profiles')
            .doc(FirebaseAuth.instance.currentUser!.uid)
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
        }
        if (mounted) setState(() => saving = false);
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
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    if (widget.pilotMode && FirebaseAuth.instance.currentUser != null) {
      loadProfile();
    }
  }

  Future<void> loadProfile() async {
    try {
      final profile =
          (await FirebaseFirestore.instance
                  .collection('customer_profiles')
                  .doc(FirebaseAuth.instance.currentUser!.uid)
                  .get())
              .data();
      if (!mounted || profile == null) return;
      if (name.text.isEmpty) name.text = profile['name'] as String? ?? '';
      if (phone.text.isEmpty) phone.text = profile['phone'] as String? ?? '';
    } on FirebaseException {
      /* Manual entry remains available. */
    }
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

  @override
  Widget build(BuildContext context) => Scaffold(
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
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 22),
            if (widget.pilotMode && FirebaseAuth.instance.currentUser != null)
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('customer_profiles')
                    .doc(FirebaseAuth.instance.currentUser!.uid)
                    .collection('addresses')
                    .limit(20)
                    .snapshots(),
                builder: (context, snapshot) {
                  if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Wrap(
                      spacing: 8,
                      children: snapshot.data!.docs
                          .map(
                            (doc) => ActionChip(
                              label: Text(doc.data()['label'] as String),
                              onPressed: () {
                                address.text = doc.data()['address'] as String;
                                instructions.text =
                                    doc.data()['instructions'] as String? ?? '';
                              },
                            ),
                          )
                          .toList(),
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
                title: const Text('Save this address for next time'),
                subtitle: const Text('Saved as Last delivery in this demo.'),
                contentPadding: EdgeInsets.zero,
              ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: locating ? null : locate,
              icon: const Icon(Icons.my_location),
              label: Text(
                locating
                    ? 'Getting location…'
                    : latitude == null
                    ? 'Use current location'
                    : 'Location attached ✓',
              ),
            ),
            if (latitude != null)
              const Text(
                'Coordinates attached. Please still enter your full address.',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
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
              style: TextStyle(color: Colors.white70, fontSize: 12),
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
