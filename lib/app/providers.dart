import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/money.dart';
import '../core/order_status.dart';
import '../core/tier.dart';
import '../data/providers.dart';
import '../models/account.dart';
import '../models/admin.dart';
import '../models/order.dart';
import '../models/cart.dart';
import '../models/category.dart';
import '../models/inventory.dart';
import '../models/page.dart';
import '../models/pharmacist.dart';
import '../models/product.dart';
import '../models/review.dart';

/// Shared with the Cart badge and the Cart/Checkout screens.
final cartProvider = StreamProvider<Cart>(
  (ref) => ref.watch(cartRepositoryProvider).watchCart(),
);

final addressesProvider = FutureProvider<List<Address>>(
  (ref) => ref.watch(accountRepositoryProvider).addresses(),
);

final cardsProvider = FutureProvider<List<SavedCard>>(
  (ref) => ref.watch(accountRepositoryProvider).cards(),
);

/// autoDispose so leaving the screen drops stale later pages. One page of the directory; the screen watches pages 0..n and concatenates them.
final pharmacistPageProvider =
    FutureProvider.autoDispose.family<Page<Pharmacist>, ({String query, int page})>(
  (ref, k) => ref
      .watch(catalogRepositoryProvider)
      .pharmacists(query: k.query, page: k.page),
);

/// Family key for a filtered product list.
final class ProductArgs {
  const ProductArgs({
    required this.pharmacistId,
    this.query = '',
    this.categoryId,
    this.tier,
    this.sort = ProductSort.newest,
  });

  final String pharmacistId;
  final String query;
  final String? categoryId;
  final Tier? tier;
  final ProductSort sort;

  ProductFilter get filter => ProductFilter(
        pharmacistId: pharmacistId,
        categoryId: categoryId,
        tier: tier,
        sort: sort,
      );

  @override
  bool operator ==(Object other) =>
      other is ProductArgs &&
      other.pharmacistId == pharmacistId &&
      other.query == query &&
      other.categoryId == categoryId &&
      other.tier == tier &&
      other.sort == sort;

  @override
  int get hashCode =>
      Object.hash(pharmacistId, query, categoryId, tier, sort);
}

final productSearchPageProvider =
    FutureProvider.autoDispose.family<Page<ProductCard>, ({ProductArgs args, int page})>(
  (ref, k) => ref.watch(catalogRepositoryProvider).searchProducts(
        query: k.args.query,
        filter: k.args.filter,
        page: k.page,
      ),
);

final productDetailProvider = FutureProvider.family<ProductDetail, String>(
  (ref, id) => ref.watch(catalogRepositoryProvider).getProduct(id),
);

final productReviewsPageProvider =
    FutureProvider.autoDispose.family<Page<Review>, ({String id, int page})>(
  (ref, k) =>
      ref.watch(catalogRepositoryProvider).productReviews(k.id, page: k.page),
);

final categoriesProvider = FutureProvider<List<Category>>(
  (ref) => ref.watch(catalogRepositoryProvider).categories(),
);

final orderListProvider =
    FutureProvider.family<Page<Order>, OrderStatus?>(
  (ref, status) => ref.watch(orderRepositoryProvider).list(status: status),
);

final orderDetailProvider = FutureProvider.family<OrderDetail, String>(
  (ref, id) => ref.watch(orderRepositoryProvider).get(id),
);

final dashboardProvider = FutureProvider<Dashboard>(
  (ref) => ref.watch(adminRepositoryProvider).dashboard(),
);

final adminCustomersProvider = FutureProvider.family<Page<CustomerRow>, String>(
  (ref, query) => ref.watch(adminRepositoryProvider).customers(query: query),
);

final adminPharmacistsProvider =
    FutureProvider.family<Page<Pharmacist>, String>(
  (ref, query) => ref.watch(inventoryRepositoryProvider).pharmacists(
        query: query,
        includeArchived: true,
      ),
);

final adminProductsProvider =
    FutureProvider.family<Page<ManagedProduct>, String>(
  (ref, query) => ref.watch(inventoryRepositoryProvider).products(
        query: query,
        includeArchived: true,
      ),
);

final managedProductProvider = FutureProvider.autoDispose.family<ManagedProduct, String>(
  (ref, id) => ref.watch(inventoryRepositoryProvider).getProduct(id),
);

final lowStockProvider = FutureProvider<List<LowStockVariant>>(
  (ref) => ref.watch(inventoryRepositoryProvider).lowStock(),
);

final shippingFeeProvider = FutureProvider<Money>(
  (ref) => ref.watch(checkoutRepositoryProvider).shippingFee(),
);
