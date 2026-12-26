import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/local_business_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../services/product_image_service.dart';
import '../../validation/contact_validation.dart';
import '../../widgets/confirm_edit_dialog.dart';

/// Owner-only setup and master-data screen backed entirely by local SQLite.
/// No route, conversion factor, price, or category is assumed: the owner enters
/// the factory's real records before any operational document can use them.
class LocalMasterDataScreen extends StatefulWidget {
  const LocalMasterDataScreen({
    super.key,
    this.imageService,
    this.initialTab = 0,
  });

  /// Injectable photo service for widget tests; production uses the default
  /// camera/gallery implementation.
  final ProductImageService? imageService;

  /// Opens a specific tab when linked from the central edits menu.
  final int initialTab;

  @override
  State<LocalMasterDataScreen> createState() => _LocalMasterDataScreenState();
}

class _LocalMasterDataScreenState extends State<LocalMasterDataScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late final ProductImageService _imageService =
      widget.imageService ?? ProductImageService();

  List<LocalProduct> _products = [];
  List<LocalSupplier> _suppliers = [];
  List<LocalCustomer> _customers = [];
  List<LocalCategory> _categories = [];
  List<LocalUnit> _units = [];
  List<LocalWarehouse> _warehouses = [];
  List<LocalLocation> _locations = [];

  bool _loading = true;
  bool _busy = false;

  /// Dropdown sentinel that opens the inline "create new" dialog instead of
  /// selecting a record.
  static const String _createNewValue = '__create_new__';

  LocalBusinessRepository get _repository =>
      context.read<LocalBusinessRepository>();

  /// Guards every pencil tap with a yes/no question so an accidental touch
  /// cannot open an edit form or change a record.
  Future<void> _confirmThen(VoidCallback edit) async {
    if (!await confirmEdit(context)) return;
    if (!mounted) return;
    edit();
  }

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 3),
    );
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait<Object>([
        _repository.listProducts(),
        _repository.listSuppliers(),
        _repository.listCustomers(),
        _repository.listCategories(),
        _repository.listUnits(),
        _repository.listWarehouses(),
        _repository.listLocations(),
      ]);
      if (!mounted) return;
      setState(() {
        _products = results[0] as List<LocalProduct>;
        _suppliers = results[1] as List<LocalSupplier>;
        _customers = results[2] as List<LocalCustomer>;
        _categories = results[3] as List<LocalCategory>;
        _units = results[4] as List<LocalUnit>;
        _warehouses = results[5] as List<LocalWarehouse>;
        _locations = results[6] as List<LocalLocation>;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      _message(
        translateContactError(error, (key) => context.tr(key)),
        isError: true,
      );
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      _message(context.tr('saved'));
      await _load();
    } catch (error) {
      if (mounted) {
        _message(
          translateContactError(error, (key) => context.tr(key)),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String value, {bool isError = false}) {
    final semantic = context.appColors;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            value,
            style: TextStyle(
              color: isError
                  ? semantic.onErrorContainer
                  : semantic.onSuccessContainer,
            ),
          ),
          backgroundColor: isError
              ? semantic.errorContainer
              : semantic.successContainer,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('masterData')),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: context.tr('refresh'),
            onPressed: _loading ? null : _load,
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: [
            Tab(text: context.tr('products')),
            Tab(text: context.tr('suppliers')),
            Tab(text: context.tr('customers')),
            Tab(text: context.tr('setup')),
          ],
        ),
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabs,
                    children: [
                      _buildProducts(),
                      _buildSuppliers(),
                      _buildCustomers(),
                      _buildSetup(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildProducts() {
    final categoryNames = {
      for (final category in _categories) category.id: category.name,
    };
    final unitNames = {for (final unit in _units) unit.id: unit.name};
    final finishedGoods = _products.where((product) => !product.isRaw).toList();
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        _addButton(
          label: context.tr('addProduct'),
          icon: Icons.add_box_outlined,
          onPressed: _categories.isEmpty || _units.isEmpty
              ? null
              : () => _promptProduct(),
        ),
        if (_categories.isEmpty || _units.isEmpty) _buildRequiredSetup(),
        const SizedBox(height: 10),
        if (finishedGoods.isEmpty)
          _empty(context.tr('noData'))
        else
          for (final product in finishedGoods)
            Card(
              child: ListTile(
                leading: _productThumbnail(product.imagePath),
                title: Text(product.name),
                subtitle: Text(
                  '${categoryNames[product.categoryId] ?? product.categoryId} · '
                  '${unitNames[product.baseUnitId] ?? product.baseUnitId}'
                  '${product.publishedPrice != null && product.publishedPrice!.isNotEmpty ? '\n${context.tr('publishedPrice')}: ${product.publishedPrice}' : ''}',
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: context.tr('edit'),
                  onPressed: () =>
                      _confirmThen(() => _promptProduct(existing: product)),
                ),
              ),
            ),
      ],
    );
  }

  /// Empty state for the Products tab while the factory still has no category
  /// or unit. The disabled "Add product" button would otherwise look like a
  /// dead screen, so both required records can be created right here.
  Widget _buildRequiredSetup() {
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.playlist_add_check_circle_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.tr('masterDataRequiredSetup'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _requiredSetupRow(
              label: context.tr('categories'),
              count: _categories.length,
              actionLabel: context.tr('addCategory'),
              onPressed: () => _promptCategory(),
            ),
            const SizedBox(height: 4),
            _requiredSetupRow(
              label: context.tr('units'),
              count: _units.length,
              actionLabel: context.tr('addUnit'),
              onPressed: () => _promptUnit(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _requiredSetupRow({
    required String label,
    required int count,
    required String actionLabel,
    required VoidCallback onPressed,
  }) {
    final done = count > 0;
    return Row(
      children: [
        Icon(
          done ? Icons.check_circle : Icons.radio_button_unchecked,
          size: 20,
          color: done ? context.appColors.success : context.appColors.warning,
        ),
        const SizedBox(width: 8),
        Expanded(child: Text('$label ($count)')),
        TextButton.icon(
          onPressed: _busy ? null : onPressed,
          icon: const Icon(Icons.add, size: 18),
          label: Text(actionLabel),
        ),
      ],
    );
  }

  /// Small square preview used in the product list.
  Widget _productThumbnail(String? path) {
    final file = ProductImageService.existingFile(path);
    if (file == null) {
      return const CircleAvatar(child: Icon(Icons.inventory_2_outlined));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.file(
        file,
        width: 46,
        height: 46,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) =>
            const CircleAvatar(child: Icon(Icons.inventory_2_outlined)),
      ),
    );
  }

  Widget _buildSuppliers() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        _addButton(
          label: context.tr('addSupplier'),
          icon: Icons.local_shipping_outlined,
          onPressed: () => _promptSupplier(),
        ),
        const SizedBox(height: 10),
        if (_suppliers.isEmpty)
          _empty(context.tr('noData'))
        else
          for (final supplier in _suppliers)
            Card(
              child: ListTile(
                title: Text(supplier.name),
                subtitle: Text(
                  [
                    if (supplier.phone.isNotEmpty) supplier.phone,
                    if (supplier.email.isNotEmpty) supplier.email,
                  ].join(' · '),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: context.tr('edit'),
                  onPressed: () =>
                      _confirmThen(() => _promptSupplier(existing: supplier)),
                ),
              ),
            ),
      ],
    );
  }

  Widget _buildCustomers() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        _addButton(
          label: context.tr('addCustomer'),
          icon: Icons.people_outline,
          onPressed: () => _promptCustomer(),
        ),
        const SizedBox(height: 10),
        if (_customers.isEmpty)
          _empty(context.tr('noData'))
        else
          for (final customer in _customers)
            Card(
              child: ListTile(
                title: Text(customer.name),
                subtitle: Text(
                  [
                    if (customer.businessType.isNotEmpty) customer.businessType,
                    if (customer.phone.isNotEmpty) customer.phone,
                    if (customer.address.isNotEmpty) customer.address,
                  ].join(' · '),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: context.tr('edit'),
                  onPressed: () =>
                      _confirmThen(() => _promptCustomer(existing: customer)),
                ),
              ),
            ),
      ],
    );
  }

  Widget _buildSetup() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        _setupSection(
          title: context.tr('categories'),
          addLabel: context.tr('addCategory'),
          children: [
            for (final category in _categories)
              ListTile(
                dense: true,
                title: Text(category.name),
                trailing: IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: context.tr('edit'),
                  onPressed: () =>
                      _confirmThen(() => _promptCategory(existing: category)),
                ),
              ),
          ],
          onAdd: () => _promptCategory(),
        ),
        _setupSection(
          title: context.tr('units'),
          addLabel: context.tr('addUnit'),
          children: [
            for (final unit in _units)
              ListTile(
                dense: true,
                title: Text(unit.name),
                subtitle: Text(_dimensionLabel(unit.dimension)),
                trailing: IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: context.tr('edit'),
                  onPressed: () =>
                      _confirmThen(() => _promptUnit(existing: unit)),
                ),
              ),
          ],
          onAdd: () => _promptUnit(),
        ),
        _setupSection(
          title: context.tr('rawMaterials'),
          addLabel: context.tr('addRawMaterial'),
          children: [
            for (final material in _products.where((product) => product.isRaw))
              ListTile(
                dense: true,
                title: Text(material.name),
                trailing: IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: context.tr('edit'),
                  onPressed: () => _confirmThen(
                    () => _promptRawMaterial(existing: material),
                  ),
                ),
              ),
          ],
          onAdd: () => _promptRawMaterial(),
        ),
        _setupSection(
          title: context.tr('warehouses'),
          addLabel: context.tr('addWarehouse'),
          children: [
            for (final warehouse in _warehouses)
              ListTile(
                dense: true,
                title: Text(warehouse.name),
                subtitle: _locationNamesFor(warehouse.id).isEmpty
                    ? null
                    : Text(_locationNamesFor(warehouse.id)),
                trailing: IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: context.tr('edit'),
                  onPressed: () =>
                      _confirmThen(() => _promptWarehouse(existing: warehouse)),
                ),
              ),
          ],
          onAdd: () => _promptWarehouse(),
        ),
      ],
    );
  }

  Widget _setupSection({
    required String title,
    required String addLabel,
    required List<Widget> children,
    VoidCallback? onAdd,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _busy ? null : onAdd,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(addLabel),
                ),
              ],
            ),
          ),
          if (children.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(
                context.tr('noData'),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            ...children,
        ],
      ),
    );
  }

  Widget _addButton({
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
  }) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: FilledButton.icon(
        onPressed: _busy ? null : onPressed,
        icon: Icon(icon, size: 18),
        label: Text(label),
      ),
    );
  }

  Widget _empty(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Future<LocalCategory?> _promptCategory({LocalCategory? existing}) async {
    final values = await _promptFields(
      title: existing == null ? context.tr('addCategory') : context.tr('edit'),
      fields: [
        _FieldSpec(
          key: 'name',
          label: context.tr('categoryName'),
          required: true,
          initial: existing?.name,
        ),
        _FieldSpec(
          key: 'active',
          label: context.tr('active'),
          toggle: true,
          initial: (existing?.active ?? true).toString(),
        ),
      ],
    );
    if (values == null || !mounted) return null;
    LocalCategory? saved;
    await _run(() async {
      saved = await _repository.upsertCategory(
        id: existing?.id,
        code:
            existing?.code ??
            _nextMasterCode('CAT', _categories.map((entry) => entry.code)),
        name: values['name']!,
        active: values['active'] == 'true',
      );
    });
    return saved;
  }

  Future<LocalProduct?> _promptRawMaterial({LocalProduct? existing}) async {
    final values = await _promptFields(
      title: existing == null
          ? context.tr('addRawMaterial')
          : context.tr('editRawMaterial'),
      fields: [
        _FieldSpec(
          key: 'name',
          label: context.tr('rawMaterialName'),
          required: true,
          initial: existing?.name,
        ),
      ],
    );
    if (values == null || !mounted) return null;
    LocalProduct? saved;
    await _run(() async {
      saved = existing == null
          ? await _repository.addRawMaterial(name: values['name']!)
          : await _repository.renameRawMaterial(
              material: existing,
              name: values['name']!,
            );
    });
    return saved;
  }

  Future<LocalUnit?> _promptUnit({LocalUnit? existing}) async {
    final values = await _promptFields(
      title: existing == null ? context.tr('addUnit') : context.tr('edit'),
      fields: [
        _FieldSpec(
          key: 'name',
          label: context.tr('unitName'),
          required: true,
          initial: existing?.name,
        ),
        _FieldSpec(
          key: 'dimension',
          label: context.tr('dimension'),
          required: true,
          initial: existing?.dimension,
          options: _dimensionOptions(),
        ),
      ],
    );
    if (values == null || !mounted) return null;
    LocalUnit? saved;
    await _run(() async {
      saved = await _repository.upsertUnit(
        id: existing?.id,
        code:
            existing?.code ??
            _nextMasterCode('UOM', _units.map((entry) => entry.code)),
        name: values['name']!,
        dimension: values['dimension']!,
      );
    });
    return saved;
  }

  /// Generates the next stable master-data code (for example `CAT-0001`).
  ///
  /// The code stays in the data because reports, stock balances, and API
  /// contracts display it, but the owner no longer has to invent or type it.
  String _nextMasterCode(String prefix, Iterable<String> existingCodes) {
    final used = existingCodes.map((code) => code.toUpperCase()).toSet();
    final pattern = RegExp('^${RegExp.escape(prefix)}-(\\d+)\$');
    var next = 1;
    for (final code in used) {
      final match = pattern.firstMatch(code);
      final value = match == null ? null : int.tryParse(match.group(1)!);
      if (value != null && value >= next) next = value + 1;
    }
    var candidate = '$prefix-${next.toString().padLeft(4, '0')}';
    while (used.contains(candidate)) {
      next++;
      candidate = '$prefix-${next.toString().padLeft(4, '0')}';
    }
    return candidate;
  }

  /// Fixed dimension keys shared with the Django catalog validation.
  ///
  /// Units can only be converted when they share the same dimension, so the
  /// owner picks from this list instead of typing a free-text key that could
  /// silently mismatch (`وزن` vs `mass`).
  Map<String, String> _dimensionOptions() {
    return {
      'mass': context.tr('dimensionMass'),
      'count': context.tr('dimensionCount'),
      'length': context.tr('dimensionLength'),
      'volume': context.tr('dimensionVolume'),
      'area': context.tr('dimensionArea'),
      'time': context.tr('dimensionTime'),
    };
  }

  /// Displays a stored dimension key with its localized label.
  ///
  /// Unknown legacy values (typed before the picker existed) are preserved
  /// verbatim so editing a unit never rewrites its saved data by surprise.
  String _dimensionLabel(String value) {
    final options = _dimensionOptions();
    for (final entry in options.entries) {
      if (entry.key == value.trim().toLowerCase()) return entry.value;
    }
    return value;
  }

  /// Storage positions live inside a warehouse, so the Setup screen shows them
  /// under the warehouse they belong to instead of as a separate section.
  String _locationNamesFor(String warehouseId) => _locations
      .where((location) => location.warehouseId == warehouseId)
      .map((location) => location.name)
      .join('، ');

  Future<void> _promptWarehouse({LocalWarehouse? existing}) async {
    final ownLocations = _locations
        .where((location) => location.warehouseId == existing?.id)
        .toList();
    final values = await _promptFields(
      title: existing == null ? context.tr('addWarehouse') : context.tr('edit'),
      fields: [
        _FieldSpec(
          key: 'name',
          label: context.tr('warehouseName'),
          required: true,
          initial: existing?.name,
        ),
        _FieldSpec(
          key: 'location',
          label: context.tr('warehouseLocation'),
          required: true,
          initial: ownLocations.isEmpty ? null : ownLocations.first.name,
        ),
        _FieldSpec(
          key: 'active',
          label: context.tr('active'),
          toggle: true,
          initial: (existing?.active ?? true).toString(),
        ),
      ],
    );
    if (values == null || !mounted) return;
    await _run(() async {
      await _repository.upsertWarehouseWithLocation(
        id: existing?.id,
        code:
            existing?.code ??
            _nextMasterCode('WH', _warehouses.map((entry) => entry.code)),
        name: values['name']!,
        locationName: values['location']!,
        active: values['active'] == 'true',
      );
    });
  }

  Future<void> _promptSupplier({LocalSupplier? existing}) async {
    final values = await _promptFields(
      title: existing == null ? context.tr('addSupplier') : context.tr('edit'),
      fields: [
        _FieldSpec(
          key: 'name',
          label: context.tr('supplierName'),
          required: true,
          personName: true,
          initial: existing?.name,
        ),
        _FieldSpec(
          key: 'phone',
          label: context.tr('phone'),
          phone: true,
          initial: existing?.phone,
        ),
        _FieldSpec(
          key: 'email',
          label: context.tr('email'),
          initial: existing?.email,
        ),
        _FieldSpec(
          key: 'address',
          label: context.tr('address'),
          initial: existing?.address,
        ),
        _FieldSpec(
          key: 'active',
          label: context.tr('active'),
          toggle: true,
          initial: (existing?.active ?? true).toString(),
        ),
      ],
    );
    if (values == null || !mounted) return;
    await _run(() async {
      await _repository.upsertSupplier(
        id: existing?.id,
        code:
            existing?.code ??
            _nextMasterCode('SUP', _suppliers.map((entry) => entry.code)),
        name: values['name']!,
        phone: values['phone']!,
        email: values['email']!,
        address: values['address']!,
        active: values['active'] == 'true',
      );
    });
  }

  Future<void> _promptCustomer({LocalCustomer? existing}) async {
    final values = await _promptFields(
      title: existing == null ? context.tr('addCustomer') : context.tr('edit'),
      fields: [
        _FieldSpec(
          key: 'name',
          label: context.tr('customerName'),
          required: true,
          personName: true,
          initial: existing?.name,
        ),
        _FieldSpec(
          key: 'phone',
          label: context.tr('phone'),
          phone: true,
          initial: existing?.phone,
        ),
        _FieldSpec(
          key: 'businessType',
          label: context.tr('businessType'),
          hint: context.tr('businessTypeHint'),
          initial: existing?.businessType,
        ),
        _FieldSpec(
          key: 'address',
          label: context.tr('address'),
          initial: existing?.address,
        ),
        _FieldSpec(
          key: 'active',
          label: context.tr('active'),
          toggle: true,
          initial: (existing?.active ?? true).toString(),
        ),
      ],
    );
    if (values == null || !mounted) return;
    await _run(() async {
      await _repository.upsertCustomer(
        id: existing?.id,
        code:
            existing?.code ??
            _nextMasterCode('CUS', _customers.map((entry) => entry.code)),
        name: values['name']!,
        phone: values['phone']!,
        businessType: values['businessType']!,
        address: values['address']!,
        active: values['active'] == 'true',
      );
    });
  }

  Future<void> _promptProduct({LocalProduct? existing}) async {
    if (_categories.isEmpty || _units.isEmpty) return;
    final name = TextEditingController(text: existing?.name ?? '');
    final description = TextEditingController(
      text: existing?.description ?? '',
    );
    final price = TextEditingController(text: existing?.publishedPrice ?? '');
    final yieldOutput = TextEditingController(
      text: existing?.yieldOutput?.toString() ?? '',
    );
    final packagePieces = TextEditingController(
      text: existing?.packagePieces?.toString() ?? '',
    );
    var categoryId = existing?.categoryId ?? _categories.first.id;
    var unitId = existing?.baseUnitId ?? _units.first.id;
    var active = existing?.active ?? true;
    var published = existing?.published ?? false;
    var removeImage = false;
    File? pickedImage;
    final formKey = GlobalKey<FormState>();
    final categoryFieldKey = GlobalKey<FormFieldState<String>>();
    final unitFieldKey = GlobalKey<FormFieldState<String>>();

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) {
          final existingPhoto = ProductImageService.existingFile(
            existing?.imagePath,
          );
          final preview = pickedImage ?? (removeImage ? null : existingPhoto);

          Future<void> pickImage(ImageSource source) async {
            try {
              final file = await _imageService.pick(source);
              if (file == null || !dialogContext.mounted) return;
              setLocal(() {
                pickedImage = file;
                removeImage = false;
              });
            } catch (_) {
              if (!mounted) return;
              _message(context.tr('imagePickFailed'), isError: true);
            }
          }

          // The photo stays at the bottom of the form so the owner fills in the
          // product details first and attaches the picture last.
          final imageSection = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr('productImage'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                height: 150,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: preview == null
                    ? Icon(
                        Icons.image_outlined,
                        size: 42,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      )
                    : Image.file(
                        preview,
                        fit: BoxFit.cover,
                        errorBuilder: (context, _, _) => Icon(
                          Icons.broken_image_outlined,
                          size: 42,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => pickImage(ImageSource.camera),
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: Text(
                        context.tr('takePhoto'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => pickImage(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: Text(
                        context.tr('chooseFromGallery'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
              if (preview != null)
                TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () => setLocal(() {
                          pickedImage = null;
                          removeImage = true;
                        }),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(context.tr('removeImage')),
                ),
            ],
          );

          return AlertDialog(
            title: Text(
              existing == null ? context.tr('addProduct') : context.tr('edit'),
            ),
            content: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: name,
                      decoration: InputDecoration(
                        labelText: context.tr('productName'),
                      ),
                      validator: _requiredValidator,
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      key: categoryFieldKey,
                      initialValue: categoryId,
                      decoration: InputDecoration(
                        labelText: context.tr('category'),
                      ),
                      items: [
                        for (final category in _categories)
                          DropdownMenuItem(
                            value: category.id,
                            child: Text(category.name),
                          ),
                        DropdownMenuItem(
                          value: _createNewValue,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.add, size: 18),
                              const SizedBox(width: 6),
                              Text(context.tr('addCategory')),
                            ],
                          ),
                        ),
                      ],
                      onChanged: (value) async {
                        if (value == _createNewValue) {
                          final created = await _promptCategory();
                          if (!dialogContext.mounted) return;
                          if (created == null) {
                            categoryFieldKey.currentState?.reset();
                            return;
                          }
                          setLocal(() => categoryId = created.id);
                          categoryFieldKey.currentState?.didChange(created.id);
                          return;
                        }
                        if (value != null) setLocal(() => categoryId = value);
                      },
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      key: unitFieldKey,
                      initialValue: unitId,
                      decoration: InputDecoration(
                        labelText: context.tr('baseUnit'),
                      ),
                      items: [
                        for (final unit in _units)
                          DropdownMenuItem(
                            value: unit.id,
                            child: Text(unit.name),
                          ),
                        DropdownMenuItem(
                          value: _createNewValue,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.add, size: 18),
                              const SizedBox(width: 6),
                              Text(context.tr('addUnit')),
                            ],
                          ),
                        ),
                      ],
                      onChanged: (value) async {
                        if (value == _createNewValue) {
                          final created = await _promptUnit();
                          if (!dialogContext.mounted) return;
                          if (created == null) {
                            unitFieldKey.currentState?.reset();
                            return;
                          }
                          setLocal(() => unitId = created.id);
                          unitFieldKey.currentState?.didChange(created.id);
                          return;
                        }
                        if (value != null) setLocal(() => unitId = value);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: description,
                      decoration: InputDecoration(
                        labelText: context.tr('description'),
                        helperText: context.tr('productDescriptionHint'),
                        helperMaxLines: 2,
                      ),
                      maxLines: 2,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('active')),
                      value: active,
                      onChanged: (value) => setLocal(() => active = value),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('published')),
                      value: published,
                      onChanged: (value) => setLocal(() => published = value),
                    ),
                    if (published)
                      TextFormField(
                        controller: price,
                        decoration: InputDecoration(
                          labelText: context.tr('publishedPrice'),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        validator: _nonNegativeDecimalValidator,
                      ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: yieldOutput,
                      decoration: InputDecoration(
                        labelText: context.tr('productYieldOutput'),
                        helperText: context.tr('productYieldOutputHint'),
                        helperMaxLines: 2,
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: _positiveDecimalValidator,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: packagePieces,
                      decoration: InputDecoration(
                        labelText: context.tr('productPackagePieces'),
                        helperText: context.tr('productPackagePiecesHint'),
                        helperMaxLines: 2,
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: _positiveDecimalValidator,
                    ),
                    const SizedBox(height: 16),
                    imageSection,
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(context.tr('cancel')),
              ),
              FilledButton(
                onPressed: () {
                  if (formKey.currentState?.validate() != true) return;
                  Navigator.pop(dialogContext, true);
                },
                child: Text(context.tr('save')),
              ),
            ],
          );
        },
      ),
    );

    if (saved == true && mounted) {
      await _run(() async {
        var imagePath = removeImage ? null : existing?.imagePath;
        if (pickedImage != null) {
          imagePath = await _imageService.persist(pickedImage!);
        }
        await _repository.upsertProduct(
          id: existing?.id,
          sku:
              existing?.sku ??
              _nextMasterCode('PRD', _products.map((entry) => entry.sku)),
          name: name.text,
          categoryId: categoryId,
          baseUnitId: unitId,
          description: description.text.trim(),
          active: active,
          published: published,
          publishedPrice: published && price.text.trim().isNotEmpty
              ? price.text.trim()
              : null,
          yieldOutput: yieldOutput.text.trim().isEmpty
              ? null
              : Decimal.parse(yieldOutput.text.trim()),
          packagePieces: packagePieces.text.trim().isEmpty
              ? null
              : Decimal.parse(packagePieces.text.trim()),
          imagePath: imagePath,
          clearImage: removeImage,
        );
        if (existing?.imagePath != null && existing!.imagePath != imagePath) {
          await _imageService.delete(existing.imagePath);
        }
      });
    }
  }

  String? _requiredValidator(String? value) {
    if (value == null || value.trim().isEmpty) {
      return context.tr('requiredField');
    }
    return null;
  }

  String? _personNameValidator(String? value) {
    final key = validatePersonNameKey(value);
    return key == null ? null : context.tr(key);
  }

  String? _phoneValidator(String? value) {
    final key = validatePhoneKey(value, required: false);
    return key == null ? null : context.tr(key);
  }

  FormFieldValidator<String>? _fieldValidator(_FieldSpec field) {
    if (field.personName) return _personNameValidator;
    if (field.phone) return _phoneValidator;
    return field.required ? _requiredValidator : null;
  }

  String? _nonNegativeDecimalValidator(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    final parsed = Decimal.tryParse(text);
    if (parsed == null || parsed < Decimal.zero) {
      return context.tr('nonNegativeNumber');
    }
    return null;
  }

  String? _positiveDecimalValidator(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    final parsed = Decimal.tryParse(text);
    if (parsed == null || parsed <= Decimal.zero) {
      return context.tr('positiveNumber');
    }
    return null;
  }

  Future<Map<String, String>?> _promptFields({
    required String title,
    required List<_FieldSpec> fields,
  }) async {
    final controllers = {
      for (final field in fields)
        if (!field.toggle && field.options == null)
          field.key: TextEditingController(text: field.initial ?? ''),
    };
    final toggles = {
      for (final field in fields)
        if (field.toggle) field.key: (field.initial ?? 'true') == 'true',
    };
    final dropdownOptions = <String, Map<String, String>>{};
    final selections = <String, String?>{};
    for (final field in fields) {
      final base = field.options;
      if (base == null) continue;
      final options = Map<String, String>.from(base);
      final initial = field.initial?.trim();
      if (initial != null &&
          initial.isNotEmpty &&
          !options.keys.any(
            (key) => key.toLowerCase() == initial.toLowerCase(),
          )) {
        // Keep legacy free-text values selectable so editing never drops them.
        options[initial] = initial;
      }
      dropdownOptions[field.key] = options;
      selections[field.key] = _matchOption(options, initial);
    }
    final formKey = GlobalKey<FormState>();

    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) => AlertDialog(
          title: Text(title),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final field in fields)
                    if (field.toggle)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(field.label),
                        value: toggles[field.key]!,
                        onChanged: (value) =>
                            setLocal(() => toggles[field.key] = value),
                      )
                    else if (field.options != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: DropdownButtonFormField<String>(
                          initialValue: selections[field.key],
                          isExpanded: true,
                          decoration: InputDecoration(labelText: field.label),
                          hint: Text(context.tr('selectDimension')),
                          items: [
                            for (final entry
                                in dropdownOptions[field.key]!.entries)
                              DropdownMenuItem(
                                value: entry.key,
                                child: Text(entry.value),
                              ),
                          ],
                          validator: _fieldValidator(field),
                          onChanged: (value) =>
                              setLocal(() => selections[field.key] = value),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: TextFormField(
                          controller: controllers[field.key],
                          decoration: InputDecoration(
                            labelText: field.label,
                            helperText: field.hint,
                          ),
                          validator: _fieldValidator(field),
                        ),
                      ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(context.tr('cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() != true) return;
                Navigator.pop(dialogContext, {
                  for (final field in fields)
                    field.key: field.toggle
                        ? toggles[field.key]!.toString()
                        : field.options != null
                        ? selections[field.key]!
                        : controllers[field.key]!.text.trim(),
                });
              },
              child: Text(context.tr('save')),
            ),
          ],
        ),
      ),
    );
    return result;
  }

  /// Resolves an initial value to an option key, ignoring letter case.
  String? _matchOption(Map<String, String> options, String? value) {
    final text = value?.trim();
    if (text == null || text.isEmpty) return null;
    for (final key in options.keys) {
      if (key.toLowerCase() == text.toLowerCase()) return key;
    }
    return null;
  }
}

class _FieldSpec {
  const _FieldSpec({
    required this.key,
    required this.label,
    this.required = false,
    this.toggle = false,
    this.personName = false,
    this.phone = false,
    this.initial,
    this.hint,
    this.options,
  });

  final String key;
  final String label;
  final bool required;
  final bool toggle;

  /// Enforces at least two words for a person's full name.
  final bool personName;

  /// Enforces a complete phone number when a value is entered.
  final bool phone;

  final String? initial;
  final String? hint;

  /// When set, the field renders as a picker of `value -> label` entries.
  final Map<String, String>? options;
}
