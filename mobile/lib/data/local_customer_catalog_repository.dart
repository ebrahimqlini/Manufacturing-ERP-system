import '../services/local_authorization.dart';
import '../services/local_permissions.dart';
import 'local_database.dart';

/// A customer-safe projection of a published product.
///
/// This type intentionally contains no cost, stock, supplier, employee, or
/// internal-note fields. Customer screens cannot obtain internal product
/// models through this repository because they do not exist in its API.
class PublishedCatalogItem {
  const PublishedCatalogItem({
    required this.productId,
    required this.sku,
    required this.name,
    required this.categoryName,
    required this.baseUnitCode,
    required this.publishedPrice,
    this.baseUnitName = '',
    this.imagePath,
  });

  final String productId;
  final String sku;
  final String name;
  final String categoryName;
  final String baseUnitCode;

  /// Human-readable unit name shown to customers; the code stays internal.
  final String baseUnitName;

  /// Local photo path for the product, or null when the owner did not attach
  /// one. The path is app-private and only rendered by the customer catalog.
  final String? imagePath;

  /// Published unit price as an exact decimal string, or null when the owner
  /// published the product without a price.
  final String? publishedPrice;

  Map<String, Object?> toJson() => {
    'productId': productId,
    'sku': sku,
    'name': name,
    'categoryName': categoryName,
    'baseUnitCode': baseUnitCode,
    'baseUnitName': baseUnitName,
    'imagePath': imagePath,
    'publishedPrice': publishedPrice,
  };
}

/// Customer-safe contact details for the factory.
///
/// Only the approved public profile fields are exposed: name, address, and
/// phone. Internal identifiers, account details, and subscription data are
/// never part of this projection.
class PublicFactoryInfo {
  const PublicFactoryInfo({
    required this.name,
    required this.address,
    required this.phone,
  });

  final String name;
  final String address;
  final String phone;
}

/// Customer-facing local catalog.
///
/// Only products explicitly marked `published = 1` and still active are
/// returned, and only through the [PublishedCatalogItem] projection. Every
/// read requires [LocalPermissions.catalogView]; customers never receive
/// internal master-data, inventory, costing, finance, supplier, or employee
/// permissions.
///
/// Customer access is independent of the factory subscription: these reads use
/// the explicit public-access check, so expiry or suspension of the factory
/// subscription never hides the published catalog, published prices, or public
/// factory information.
class LocalCustomerCatalogRepository {
  LocalCustomerCatalogRepository(
    this._localDatabase, {
    LocalAuthorizationService? authorization,
    ActorContext? Function()? fallbackActor,
  }) : _authorization =
           authorization ??
           LocalAuthorizationService(
             _localDatabase,
             fallbackActor: fallbackActor,
           );

  final LocalDatabase _localDatabase;
  final LocalAuthorizationService _authorization;

  Future<List<PublishedCatalogItem>> listPublishedProducts() async {
    await _authorization.requireCustomerPublicAccess(
      LocalPermissions.catalogView,
    );
    final rows = await _localDatabase.database.rawQuery('''
      SELECT p.id AS product_id,
             p.sku AS sku,
             p.name AS name,
             c.name AS category_name,
             u.code AS unit_code,
             u.name AS unit_name,
             p.image_path AS image_path,
             p.published_price AS published_price
        FROM products p
        JOIN product_categories c ON c.id = p.category_id
        JOIN units u ON u.id = p.base_unit_id
       WHERE p.published = 1
         AND p.active = 1
       ORDER BY p.name ASC
    ''');
    return rows
        .map(
          (row) => PublishedCatalogItem(
            productId: row['product_id']! as String,
            sku: row['sku']! as String,
            name: row['name']! as String,
            categoryName: row['category_name']! as String,
            baseUnitCode: row['unit_code']! as String,
            baseUnitName: row['unit_name'] as String? ?? '',
            imagePath: row['image_path'] as String?,
            publishedPrice: row['published_price'] as String?,
          ),
        )
        .toList();
  }

  /// Approved public factory information for the customer portal, so the
  /// customer can contact the factory directly. Requires the same
  /// catalog-level access as the published price list.
  Future<PublicFactoryInfo> factoryInfo() async {
    await _authorization.requireCustomerPublicAccess(
      LocalPermissions.catalogView,
    );
    final rows = await _localDatabase.database.query(
      'factory_profile',
      columns: ['factory_name', 'address', 'phone'],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError(
        'The factory profile is not provisioned on this device.',
      );
    }
    final row = rows.single;
    return PublicFactoryInfo(
      name: row['factory_name']! as String,
      address: row['address']! as String,
      phone: row['phone']! as String,
    );
  }
}
