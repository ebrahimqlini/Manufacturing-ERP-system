import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/local_customer_catalog_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/error_text.dart';
import '../../services/local_identity_service.dart';
import '../../services/product_image_service.dart';
import '../login_screen.dart';

/// Customer-safe offline catalog.
///
/// Uses only [LocalCustomerCatalogRepository], whose API returns published
/// products and approved public contact details. Delivery addresses, branches,
/// orders, quotations, carts, checkout, and payments are deliberately absent.
class CustomerCatalogScreen extends StatefulWidget {
  const CustomerCatalogScreen({super.key});

  @override
  State<CustomerCatalogScreen> createState() => _CustomerCatalogScreenState();
}

class _CustomerCatalogScreenState extends State<CustomerCatalogScreen> {
  List<PublishedCatalogItem> _items = const [];
  PublicFactoryInfo? _factory;
  bool _loading = true;
  String? _error;

  LocalCustomerCatalogRepository get _repository =>
      context.read<LocalCustomerCatalogRepository>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        _repository.listPublishedProducts(),
        _repository.factoryInfo(),
      ]);
      if (!mounted) return;
      setState(() {
        _items = results[0] as List<PublishedCatalogItem>;
        _factory = results[1] as PublicFactoryInfo;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = localizedError(context, error);
        _loading = false;
      });
    }
  }

  Future<void> _signOut() async {
    await context.read<LocalIdentityService>().logout();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('customerCatalogTitle')),
        actions: [
          IconButton(
            tooltip: context.tr('refresh'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: context.tr('signOut'),
            onPressed: _signOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 48,
                      color: context.appColors.error,
                    ),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _load,
                      child: Text(context.tr('refresh')),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Text(
                    context.tr('customerCatalogSubtitle'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (_factory != null) ...[
                    const SizedBox(height: 12),
                    _factoryCard(_factory!),
                  ],
                  const SizedBox(height: 12),
                  if (_items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        context.tr('noPublishedProducts'),
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    ..._items.map(_itemCard),
                ],
              ),
            ),
    );
  }

  Widget _factoryCard(PublicFactoryInfo factory) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.factory_outlined, color: context.appColors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    factory.name,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(context.tr('contactFactoryDirectly')),
            if (factory.address.trim().isNotEmpty)
              Text('${context.tr('factoryAddressLabel')}: ${factory.address}'),
            if (factory.phone.trim().isNotEmpty)
              SelectableText(
                '${context.tr('factoryPhoneLabel')}: ${factory.phone}',
              ),
          ],
        ),
      ),
    );
  }

  Widget _itemCard(PublishedCatalogItem item) {
    final price = item.publishedPrice;
    final photo = ProductImageService.existingFile(item.imagePath);
    final unit = item.baseUnitName.isNotEmpty
        ? item.baseUnitName
        : item.baseUnitCode;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: photo == null
            ? const CircleAvatar(child: Icon(Icons.inventory_2_outlined))
            : ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.file(
                  photo,
                  width: 52,
                  height: 52,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const CircleAvatar(
                    child: Icon(Icons.inventory_2_outlined),
                  ),
                ),
              ),
        title: Text(item.name),
        subtitle: Text('${item.categoryName} · $unit'),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              context.tr('publishedPriceLabel'),
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            Text(
              price == null || price.isEmpty
                  ? context.tr('priceOnRequest')
                  : price,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }
}
