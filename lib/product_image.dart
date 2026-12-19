import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';

class ProductImage extends StatefulWidget {
  const ProductImage({
    super.key,
    required this.path,
    this.size = 56,
    this.sampleAsset,
    this.sampleIcon,
    this.semanticLabel,
    this.borderRadius = 12,
  });

  final String? path;
  final String? sampleAsset;
  final String? sampleIcon;
  final double size;
  final String? semanticLabel;
  final double borderRadius;

  @override
  State<ProductImage> createState() => _ProductImageState();
}

class _ProductImageState extends State<ProductImage> {
  static final RegExp _sampleAssetPattern = RegExp(
    r'^assets/products/(?:[0-9]|1[0-5])\.png$',
  );

  String? _cachedPath;
  Future<String>? _urlFuture;

  @override
  void initState() {
    super.initState();
    _syncUrlFuture();
  }

  @override
  void didUpdateWidget(covariant ProductImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _syncUrlFuture();
    }
  }

  void _syncUrlFuture() {
    final trimmedPath = widget.path?.trim() ?? '';
    if (trimmedPath.isEmpty) {
      _cachedPath = null;
      _urlFuture = null;
      return;
    }
    if (_cachedPath == trimmedPath && _urlFuture != null) return;
    _cachedPath = trimmedPath;
    _urlFuture = FirebaseStorage.instance.ref(trimmedPath).getDownloadURL();
  }

  Widget _buildPlaceholder() {
    return Container(
      width: widget.size,
      height: widget.size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.cardElevated,
        borderRadius: BorderRadius.circular(widget.borderRadius),
        border: Border.all(color: AppColors.border),
      ),
      child: Icon(
        Icons.inventory_2_outlined,
        size: (widget.size * 0.42).clamp(16.0, 36.0),
        color: AppColors.textSubtle,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = _buildPlaceholder();
    final trimmedPath = widget.path?.trim() ?? '';
    final asset = widget.sampleAsset?.trim();
    final icon = widget.sampleIcon?.trim();

    Widget content;
    if (trimmedPath.isEmpty &&
        asset != null &&
        _sampleAssetPattern.hasMatch(asset)) {
      content = ClipRRect(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        child: Image.asset(
          asset,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => placeholder,
        ),
      );
    } else if (trimmedPath.isEmpty && icon != null && icon.isNotEmpty) {
      content = Container(
        width: widget.size,
        height: widget.size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.cardElevated,
          borderRadius: BorderRadius.circular(widget.borderRadius),
          border: Border.all(color: AppColors.border),
        ),
        child: Text(icon, style: TextStyle(fontSize: widget.size * 0.52)),
      );
    } else if (trimmedPath.isEmpty || _urlFuture == null) {
      content = placeholder;
    } else {
      content = FutureBuilder<String>(
        future: _urlFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError || !snapshot.hasData) return placeholder;
          final url = snapshot.data!;
          return ClipRRect(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            child: Image.network(
              url,
              width: widget.size,
              height: widget.size,
              fit: BoxFit.cover,
              loadingBuilder: (context, child, progress) {
                if (progress == null) return child;
                return placeholder;
              },
              errorBuilder: (_, _, _) => placeholder,
            ),
          );
        },
      );
    }

    if (widget.semanticLabel != null && widget.semanticLabel!.isNotEmpty) {
      return Semantics(
        label: widget.semanticLabel,
        image: true,
        child: ExcludeSemantics(child: content),
      );
    }
    return content;
  }
}
