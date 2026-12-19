import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'product_image.dart';
import 'voice_search.dart';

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
  static const List<String> _suggestedPrompts = <String>[
    'Breakfast under ₹150',
    'Fresh vegetables',
    'Quick snacks',
    'Home cleaning',
  ];

  final TextEditingController question = TextEditingController();
  bool busy = false;
  bool listening = false;
  bool isError = false;
  String? message;
  List<Map<String, dynamic>> products = <Map<String, dynamic>>[];

  @override
  void dispose() {
    question.dispose();
    super.dispose();
  }

  Future<void> ask([String? overridePrompt]) async {
    if (busy) return;
    if (overridePrompt != null) {
      question.text = overridePrompt;
      question.selection = TextSelection.collapsed(
        offset: overridePrompt.length,
      );
    }
    final prompt = question.text.trim();
    if (prompt.length < 2) {
      setState(() {
        isError = true;
        message = 'Enter a shopping question first.';
      });
      return;
    }
    setState(() {
      busy = true;
      isError = false;
      message = null;
      products = <Map<String, dynamic>>[];
    });
    try {
      final result = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('suggestSandboxProducts')
          .call({'question': prompt});
      final data = readMap(result.data);
      final entries = readList(data['products'])
          .map(readMap)
          .where((item) => readString(item['id']).isNotEmpty)
          .toList();
      if (!mounted) return;
      setState(() {
        products = entries;
        isError = false;
        message = entries.isEmpty
            ? 'No matching available products found. Try another request.'
            : 'Here are ${entries.length} available matches from the catalogue.';
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        isError = true;
        message = e.message ?? 'The assistant is unavailable right now.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isError = true;
        message = 'The assistant is unavailable. Please try again.';
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> voice() async {
    if (listening || busy) return;
    setState(() => listening = true);
    try {
      final text = await listenForSearch();
      if (!mounted) return;
      if (text.trim().isEmpty) {
        setState(() {
          isError = true;
          message = 'Did not catch that. Please try speaking again.';
        });
        return;
      }
      question.text = text;
      await ask();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isError = true;
        message =
            'Voice input unavailable. Allow microphone access or type your question.';
      });
    } finally {
      if (mounted) setState(() => listening = false);
    }
  }

  Widget _buildProductCard(Map<String, dynamic> data) {
    final id = readString(data['id']);
    final name = readString(data['name'], 'Product');
    final unit = readString(data['unit']);
    final category = readString(data['category']);
    final pricePaise = readInt(data['pricePaise']);
    final mrpPaise = readInt(data['mrpPaise']);
    final off = discountPercent(pricePaise, mrpPaise);
    final hasStock = data.containsKey('availableStock');
    final stock = hasStock ? readInt(data['availableStock']) : 99;
    final outOfStock = hasStock && stock <= 0;
    final lowStock = hasStock && stock > 0 && stock <= 5;
    final imagePath = readString(data['imagePath']);
    final sampleAsset = readString(data['sampleAsset']);
    final sampleIcon = readString(data['sampleIcon']);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Stack(
              children: [
                ProductImage(
                  path: imagePath.isEmpty ? null : imagePath,
                  sampleAsset: sampleAsset.isEmpty ? null : sampleAsset,
                  sampleIcon: sampleIcon.isEmpty ? null : sampleIcon,
                  size: 64,
                  semanticLabel: name,
                ),
                if (off > 0)
                  Positioned(
                    top: 4,
                    left: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.emerald,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$off% OFF',
                        style: const TextStyle(
                          color: AppColors.bg,
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                  if (unit.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      unit,
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (category.isNotEmpty)
                        StatusPill(
                          label: shortCategoryLabel(category),
                          color: AppColors.blue,
                          icon: categoryIcon(category),
                        ),
                      if (outOfStock)
                        const StatusPill(
                          label: 'Out of stock',
                          color: AppColors.coral,
                        )
                      else if (lowStock)
                        StatusPill(
                          label: 'Only $stock left',
                          color: AppColors.amber,
                        )
                      else if (hasStock)
                        const StatusPill(
                          label: 'In stock',
                          color: AppColors.emerald,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(
                        formatPaise(pricePaise),
                        style: const TextStyle(
                          color: AppColors.lime,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      if (mrpPaise > pricePaise) ...[
                        const SizedBox(width: 6),
                        Text(
                          formatPaise(mrpPaise),
                          style: const TextStyle(
                            color: AppColors.textSubtle,
                            fontSize: 12,
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: outOfStock || id.isEmpty
                  ? null
                  : () => Navigator.pop(context, id),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                minimumSize: const Size(64, 38),
              ),
              child: Text(outOfStock ? 'OUT' : 'ADD'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
            const SizedBox(height: 6),
            const Text(
              'Ask for products or ideas. Your question and the demo catalogue are sent to Gemini; avoid sharing private information.',
              style: TextStyle(color: AppColors.textMuted, height: 1.35),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _suggestedPrompts
                  .map(
                    (prompt) => ActionChip(
                      avatar: const Icon(
                        Icons.auto_awesome_rounded,
                        size: 14,
                        color: AppColors.lime,
                      ),
                      label: Text(prompt),
                      onPressed: busy ? null : () => ask(prompt),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: question,
              maxLength: 300,
              onSubmitted: (_) => ask(),
              decoration: InputDecoration(
                hintText: 'Try: breakfast under ₹150',
                prefixIcon: const Icon(Icons.auto_awesome_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Speak your question',
                  onPressed: listening || busy ? null : voice,
                  icon: Icon(
                    listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                    color: listening ? AppColors.lime : AppColors.textMuted,
                  ),
                ),
              ),
            ),
            const Text(
              'Voice may be processed by your browser’s speech service.',
              style: TextStyle(color: AppColors.textSubtle, fontSize: 12),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: busy ? null : () => ask(),
                icon: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.bg,
                        ),
                      )
                    : const Icon(Icons.auto_awesome_rounded, size: 18),
                label: Text(busy ? 'Finding ideas…' : 'Ask Flash AI'),
              ),
            ),
            const SizedBox(height: 14),
            if (message != null && isError)
              Expanded(
                child: SingleChildScrollView(
                  child: ErrorStateCard(
                    message: message!,
                    onRetry: question.text.trim().length >= 2
                        ? () => ask()
                        : null,
                  ),
                ),
              )
            else ...[
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    message!,
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Expanded(
                child: busy && products.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : products.isEmpty && message == null
                    ? const SingleChildScrollView(
                        child: EmptyStateCard(
                          icon: Icons.auto_awesome_outlined,
                          title: 'Ask for quick recommendations',
                          subtitle:
                              'Tap a suggested prompt above or describe what you need and your budget.',
                        ),
                      )
                    : ListView.separated(
                        itemCount: products.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) =>
                            _buildProductCard(products[index]),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
