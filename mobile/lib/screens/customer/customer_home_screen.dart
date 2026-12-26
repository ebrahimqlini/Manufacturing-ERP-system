import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../models/customer_models.dart';
import '../../providers/auth_provider.dart';
import '../../services/customer_service.dart';
import '../settings_screen.dart';
import 'create_order_request_screen.dart';
import 'customer_delivery_locations_screen.dart';

class CustomerHomeScreen extends StatefulWidget {
  const CustomerHomeScreen({super.key});

  @override
  State<CustomerHomeScreen> createState() => _CustomerHomeScreenState();
}

class _CustomerHomeScreenState extends State<CustomerHomeScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = Provider.of<AuthProvider>(context);
    final colors = Theme.of(context).colorScheme;
    final appBarForeground =
        Theme.of(context).appBarTheme.foregroundColor ??
        Theme.of(context).colorScheme.onPrimary;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr('customerPortal'),
              style: const TextStyle(fontSize: 16),
            ),
            Text(
              auth.currentUser?.customerNameAr ??
                  auth.currentUser?.displayName ??
                  "",
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.normal,
                color: appBarForeground.withValues(alpha: 0.8),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () {
              Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: appBarForeground,
          labelColor: appBarForeground,
          unselectedLabelColor: appBarForeground.withValues(alpha: 0.72),
          tabs: [
            Tab(
              icon: const Icon(Icons.storefront_outlined),
              text: context.tr('productCatalog'),
            ),
            Tab(
              icon: const Icon(Icons.receipt_long_outlined),
              text: context.tr('myOrders'),
            ),
            Tab(
              icon: const Icon(Icons.person_outline),
              text: context.tr('accountData'),
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [_buildCatalogTab(), _buildOrdersTab(), _buildAccountTab()],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: colors.primary,
        foregroundColor: colors.onPrimary,
        icon: const Icon(Icons.add_shopping_cart),
        label: Text(context.tr('createOrderRequest')),
        onPressed: () async {
          final res = await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const CreateOrderRequestScreen()),
          );
          if (res == true) {
            _tabController.animateTo(1);
          }
        },
      ),
    );
  }

  Widget _buildCatalogTab() {
    final service = Provider.of<CustomerService>(context, listen: false);
    final colors = Theme.of(context).colorScheme;

    return FutureBuilder<List<CustomerProduct>>(
      future: service.getProducts(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Text('${context.tr('error')}: ${snapshot.error}'),
          );
        }
        final products = snapshot.data ?? [];
        if (products.isEmpty) {
          return Center(child: Text(context.tr('noData')));
        }

        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: products.length,
          itemBuilder: (context, index) {
            final p = products[index];
            return Card(
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: colors.surfaceContainerHighest,
                  child: Icon(
                    Icons.coffee_outlined,
                    color: colors.primary,
                  ),
                ),
                title: Text(p.nameAr),
                subtitle: Text('${context.tr('baseUnit')}: ${p.baseUnit}'),
                trailing: p.referencePrice != null
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '${p.referencePrice} ${p.referencePriceUnit ?? ''}'
                                .trim(),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: context.appColors.success,
                            ),
                          ),
                          Text(
                            context.tr('referencePrice'),
                            style: TextStyle(
                              fontSize: 10,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ],
                      )
                    : null,
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildOrdersTab() {
    final service = Provider.of<CustomerService>(context, listen: false);

    return FutureBuilder<List<CustomerOrderSummary>>(
      future: service.getOrders(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Text('${context.tr('error')}: ${snapshot.error}'),
          );
        }
        final orders = snapshot.data ?? [];
        if (orders.isEmpty) {
          return Center(child: Text(context.tr('noData')));
        }

        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: orders.length,
          itemBuilder: (context, index) {
            final o = orders[index];
            return Card(
              child: ListTile(
                title: Text(
                  o.orderNumber,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${context.tr('orderDate')}: ${o.orderDate}'),
                    if (o.customerReference != null)
                      Text(
                        '${context.tr('customerReference')}: ${o.customerReference}',
                      ),
                    Text('${context.tr('orderedValue')}: ${o.orderedValue}'),
                    Text('${context.tr('shippedValue')}: ${o.shippedValue}'),
                    if (o.shipmentStateDisplay.isNotEmpty)
                      Text(
                        '${context.tr('shipmentState')}: ${o.shipmentStateDisplay}',
                      ),
                    const SizedBox(height: 4),
                    Text(
                      '${context.tr('pricingStatus')}: ${_pricingStatusLabel(o.pricingStatus)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: o.pricingStatus == 'PENDING_REVIEW'
                            ? context.appColors.warning
                            : context.appColors.success,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                trailing: Chip(
                  label: Text(
                    o.statusDisplay,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  String _pricingStatusLabel(String status) {
    switch (status) {
      case 'PENDING_REVIEW':
        return context.tr('pendingReview');
      case 'RECORDED':
        return context.tr('recordedPrice');
      case 'UNPRICED':
        return context.tr('unpriced');
      default:
        return status;
    }
  }

  Widget _buildAccountTab() {
    final service = Provider.of<CustomerService>(context, listen: false);
    final colors = Theme.of(context).colorScheme;

    return FutureBuilder<CustomerProfile>(
      future: service.getProfile(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Text('${context.tr('error')}: ${snapshot.error}'),
          );
        }
        final p = snapshot.data;
        if (p == null) {
          return Center(child: Text(context.tr('noData')));
        }

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 36,
                      backgroundColor: colors.primary,
                      child: Icon(
                        Icons.business,
                        color: colors.onPrimary,
                        size: 36,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      p.nameAr,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Divider(height: 24),
                    _profileRow(context.tr('contactPerson'), p.contactPerson),
                    _profileRow(context.tr('phone'), p.phone),
                    // WhatsApp is only shown when it differs from the phone.
                    _profileRow(
                      context.tr('whatsapp'),
                      p.whatsapp.isNotEmpty
                          ? p.whatsapp
                          : context.tr('sameAsPhone'),
                    ),
                    _profileRow(context.tr('email'), p.email),
                    _profileRow(context.tr('address'), p.address),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: Icon(
                  Icons.local_shipping_outlined,
                  color: colors.primary,
                ),
                title: Text(context.tr('deliveryLocations')),
                subtitle: Text(context.tr('deliveryLocationsNavHint')),
                trailing: const Icon(Icons.arrow_forward_ios, size: 14),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const CustomerDeliveryLocationsScreen(),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _profileRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 13,
            ),
          ),
          Text(
            value.isNotEmpty ? value : '-',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
