import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';

class ProductImage extends StatelessWidget {
  const ProductImage({
    super.key,
    required this.path,
    this.size = 56,
    this.sampleAsset,
    this.sampleIcon,
  });
  final String? path;
  final String? sampleAsset;
  final String? sampleIcon;
  final double size;
  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xff303a30),
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Icon(Icons.inventory_2_outlined),
    );
    if ((path == null || path!.isEmpty) &&
        sampleAsset != null &&
        RegExp(r'^assets/products/(?:[0-9]|1[0-5])\.png$')
            .hasMatch(sampleAsset!)) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.asset(
          sampleAsset!,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => placeholder,
        ),
      );
    }
    if ((path == null || path!.isEmpty) &&
        sampleIcon != null &&
        sampleIcon!.isNotEmpty) {
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xff303a30),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(sampleIcon!, style: TextStyle(fontSize: size * 0.55)),
      );
    }
    if (path == null || path!.isEmpty) return placeholder;
    return FutureBuilder<String>(
      future: FirebaseStorage.instance.ref(path!).getDownloadURL(),
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.hasError) return placeholder;
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.network(
            snapshot.data!,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
          ),
        );
      },
    );
  }
}
