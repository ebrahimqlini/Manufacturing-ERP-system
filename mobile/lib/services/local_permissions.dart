/// Permission codes enforced at the local repository/service boundary.
///
/// The model builds on the existing `permission_grants` table rather than
/// inventing a new role system:
///
/// - The provisioned factory owner is granted the wildcard
///   [ownerWildcard] (plus `owner.subscription`), which satisfies every
///   repository check.
/// - Employees are granted individual granular codes from
///   [employeeAssignable]; they never receive the wildcard and can never
///   grant platform-administrator authority.
/// - Customers receive only [catalogView] and may read only explicitly
///   published customer-safe catalog data.
///
/// Missing permission context is never permissive: a repository call
/// without a resolvable actor is rejected.
class LocalPermissions {
  const LocalPermissions._();

  /// Wildcard held only by the provisioned factory owner.
  static const String ownerWildcard = 'owner.full_access';

  /// Owner-only subscription management (importing entitlement packages).
  static const String subscriptionManage = 'owner.subscription';

  // ---- Master data ----
  static const String masterDataView = 'masterdata.view';
  static const String masterDataManage = 'masterdata.manage';

  // ---- Catalog publication ----
  static const String catalogView = 'catalog.view';
  static const String catalogPublish = 'catalog.publish';

  // ---- Inventory ----
  static const String inventoryRead = 'inventory.read';
  static const String inventoryWrite = 'inventory.write';

  // ---- Purchasing ----
  static const String purchasingView = 'purchasing.view';
  static const String purchasingOrder = 'purchasing.order';
  static const String purchasingReceive = 'purchasing.receive';

  // ---- Production ----
  static const String productionView = 'production.view';
  static const String productionManage = 'production.manage';
  static const String productionProgress = 'production.progress';
  static const String productionMaterial = 'production.material';
  static const String productionWaste = 'production.waste';
  static const String finishedGoodsReceive = 'finishedgoods.receive';

  // ---- Sales ----
  static const String salesView = 'sales.view';
  static const String salesManage = 'sales.manage';

  // ---- Finance / costing ----
  static const String financeView = 'finance.view';
  static const String financeManage = 'finance.manage';

  // ---- Reports ----
  static const String reportsView = 'reports.view';

  // ---- Device administration ----
  static const String identityManage = 'identity.manage';
  static const String backupManage = 'backup.manage';

  /// The complete set of granular permissions an owner may assign to a
  /// local employee. The wildcard, subscription management, and customer
  /// permissions are never assignable to employees.
  static const List<String> employeeAssignable = [
    masterDataView,
    masterDataManage,
    inventoryRead,
    inventoryWrite,
    purchasingView,
    purchasingOrder,
    purchasingReceive,
    productionView,
    productionManage,
    productionProgress,
    productionMaterial,
    productionWaste,
    finishedGoodsReceive,
    salesView,
    salesManage,
    financeView,
    financeManage,
    reportsView,
  ];

  /// The complete set granted to a locally redeemed customer principal:
  /// read access to the published catalog only.
  static const List<String> customerAssignable = [catalogView];

  static bool isAssignableToEmployee(String code) =>
      employeeAssignable.contains(code);

  static bool isAssignableToCustomer(String code) =>
      customerAssignable.contains(code);
}
