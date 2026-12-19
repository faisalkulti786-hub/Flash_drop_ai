import 'package:cloud_functions/cloud_functions.dart';

import 'voice_search.dart';

import 'package:flutter/material.dart';

/// An integration boundary: recommendations must use the supplied catalogue.
abstract interface class ShoppingCopilot {
  Future<CopilotResult> suggest(String question, List<CopilotItem> catalogue);
}

class CopilotItem {
  const CopilotItem({
    required this.id,
    required this.name,
    required this.pricePaise,
  });
  final String id, name;
  final int pricePaise;
}

class CopilotResult {
  const CopilotResult({required this.message, required this.productIds});
  final String message;
  final List<String> productIds;
}

class UnavailableCopilot implements ShoppingCopilot {
  const UnavailableCopilot();
  @override
  Future<CopilotResult> suggest(
    String question,
    List<CopilotItem> catalogue,
  ) async => const CopilotResult(
    message: 'Shopping assistance is not configured yet.',
    productIds: [],
  );
}

class ShoppingCopilotPage extends StatefulWidget {
  const ShoppingCopilotPage({super.key});
  @override
  State<ShoppingCopilotPage> createState() => _ShoppingCopilotPageState();
}

class _ShoppingCopilotPageState extends State<ShoppingCopilotPage> {
  final question = TextEditingController();
  bool busy = false, listening = false;
  String? message;
  List<Map<String, dynamic>> products = [];
  @override
  void dispose() {
    question.dispose();
    super.dispose();
  }

  Future<void> ask() async {
    if (busy) return;
    final prompt = question.text.trim();
    if (prompt.length < 2) {
      setState(() => message = 'Enter a shopping question first.');
      return;
    }
    setState(() {
      busy = true;
      message = null;
      products = [];
    });
    try {
      final result = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('suggestSandboxProducts')
          .call({'question': prompt});
      final data = Map<String, dynamic>.from(result.data as Map);
      final entries = (data['products'] as List)
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      if (!mounted) return;
      setState(() {
        products = entries;
        message = entries.isEmpty
            ? 'No matching available products found. Try another request.'
            : 'Here are some available matches from the demo catalogue.';
      });
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        setState(() => message = e.message ?? 'The assistant is unavailable.');
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message = 'The assistant is unavailable. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> voice() async {
    setState(() => listening = true);
    try {
      final text = await listenForSearch();
      if (mounted) {
        question.text = text;
        await ask();
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message = 'Voice input unavailable. Allow microphone access or type your question.',
        );
      }
    } finally {
      if (mounted) setState(() => listening = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Flash AI')),
    body: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Your shopping copilot',
            style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          const Text(
            'Ask for products or ideas. Your question and the demo catalogue are sent to Gemini; avoid sharing private information.',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: question,
            maxLength: 300,
            onSubmitted: (_) => ask(),
            decoration: InputDecoration(
              hintText: 'Try: breakfast under ₹100',
              prefixIcon: const Icon(Icons.auto_awesome),
              suffixIcon: IconButton(
                tooltip: 'Speak your question',
                onPressed: listening || busy ? null : voice,
                icon: Icon(listening ? Icons.mic : Icons.mic_none),
              ),
            ),
          ),
          const Text(
            'Voice may be processed by your browser’s speech service.',
            style: TextStyle(color: Colors.white60, fontSize: 12),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: busy ? null : ask,
              child: Text(busy ? 'Finding ideas…' : 'Ask Flash AI'),
            ),
          ),
          const SizedBox(height: 16),
          if (message != null)
            Text(message!, style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              children: products
                  .map(
                    (data) => Card(
                      child: ListTile(
                        title: Text(data['name'] as String),
                        subtitle: Text(data['unit'] as String? ?? ''),
                        trailing: TextButton(
                          onPressed: () =>
                              Navigator.pop(context, data['id'] as String),
                          child: Text(
                            'ADD · ₹${((data['pricePaise'] as num) / 100).toStringAsFixed(2)}',
                          ),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ),
    ),
  );
}
