import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/providers.dart';
import '../features/admin/admin_screens.dart';
import '../features/auth/auth_screens.dart';
import '../features/customer/cart_checkout_screens.dart';
import '../features/customer/catalog_screens.dart';
import '../features/customer/profile_screens.dart';
import '../models/app_user.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  final subscription = ref.listen(currentUserProvider, (_, __) => refresh.value++);
  ref.onDispose(() {
    subscription.close();
    refresh.dispose();
  });

  return GoRouter(
    refreshListenable: refresh,
    initialLocation: '/splash',
    redirect: (context, state) {
      final auth = ref.read(currentUserProvider);
      if (auth.isLoading) return null;
      final user = auth.value;
      final location = state.matchedLocation;

      if (user == null) {
        if (location == '/splash') return '/auth/login';
        return location.startsWith('/auth') ? null : '/auth/login';
      }
      if (location == '/splash' || location.startsWith('/auth')) {
        return user.role == UserRole.admin ? '/admin' : '/home';
      }
      if (user.role == UserRole.admin && !location.startsWith('/admin')) {
        return '/admin';
      }
      if (user.role == UserRole.customer && location.startsWith('/admin')) {
        return '/home';
      }
      return null;
    },
    routes: [
      // Auth
      GoRoute(path: '/splash', builder: (_, __) => const SplashScreen()),
      GoRoute(path: '/auth/login', builder: (_, __) => const LoginScreen()),
      GoRoute(path: '/auth/signup', builder: (_, __) => const SignUpScreen()),
      GoRoute(path: '/auth/forgot', builder: (_, __) => const ForgotPasswordScreen()),
      GoRoute(path: '/auth/new-password', builder: (_, __) => const SetNewPasswordScreen()),
      GoRoute(path: '/auth/check-email', builder: (_, __) => const CheckEmailScreen()),

      // Customer: shop
      GoRoute(path: '/home', builder: (_, __) => const HomeScreen()),
      GoRoute(
        path: '/pharmacist/:pharmacistId',
        builder: (_, __) => const PharmacistProductsScreen(),
      ),
      GoRoute(path: '/product/:productId', builder: (_, __) => const ProductScreen()),
      GoRoute(
        path: '/product/:productId/reviews',
        builder: (_, __) => const AllReviewsScreen(),
      ),
      GoRoute(path: '/cart', builder: (_, __) => const CartScreen()),
      GoRoute(path: '/checkout', builder: (_, __) => const CheckoutScreen()),
      GoRoute(path: '/order-placed', builder: (_, __) => const OrderPlacedScreen()),

      // Customer: profile and account
      GoRoute(path: '/profile', builder: (_, __) => const ProfileScreen()),
      GoRoute(path: '/profile/edit', builder: (_, __) => const EditProfileScreen()),
      GoRoute(path: '/orders', builder: (_, __) => const MyOrdersScreen()),
      GoRoute(path: '/orders/:orderId', builder: (_, __) => const OrderDetailScreen()),
      GoRoute(path: '/reviews/:orderItemId', builder: (_, __) => const WriteReviewScreen()),
      GoRoute(path: '/addresses', builder: (_, __) => const AddressesScreen()),
      GoRoute(path: '/addresses/new', builder: (_, __) => const AddressEditorScreen()),
      GoRoute(
        path: '/addresses/:addressId',
        builder: (_, __) => const AddressEditorScreen(),
      ),
      GoRoute(path: '/cards', builder: (_, __) => const CardsScreen()),
      GoRoute(path: '/cards/new', builder: (_, __) => const AddCardScreen()),

      // Admin
      GoRoute(path: '/admin', builder: (_, __) => const AdminDashboardScreen()),
      GoRoute(path: '/admin/products', builder: (_, __) => const AdminProductsScreen()),
      GoRoute(path: '/admin/products/new', builder: (_, __) => const ProductEditorScreen()),
      GoRoute(
        path: '/admin/products/:productId',
        builder: (_, __) => const ProductEditorScreen(),
      ),
      GoRoute(path: '/admin/orders', builder: (_, __) => const AdminOrdersScreen()),
      GoRoute(
        path: '/admin/orders/:orderId',
        builder: (_, __) => const AdminOrderDetailScreen(),
      ),
      GoRoute(path: '/admin/pharmacists', builder: (_, __) => const AdminPharmacistsScreen()),
      GoRoute(
        path: '/admin/pharmacists/new',
        builder: (_, __) => const PharmacistEditorScreen(),
      ),
      GoRoute(
        path: '/admin/pharmacists/:pharmacistId',
        builder: (_, __) => const PharmacistEditorScreen(),
      ),
      GoRoute(path: '/admin/categories', builder: (_, __) => const AdminCategoriesScreen()),
      GoRoute(
        path: '/admin/categories/new',
        builder: (_, __) => const CategoryEditorScreen(),
      ),
      GoRoute(
        path: '/admin/categories/:categoryId',
        builder: (_, __) => const CategoryEditorScreen(),
      ),
      GoRoute(path: '/admin/customers', builder: (_, __) => const AdminCustomersScreen()),
      GoRoute(path: '/admin/settings', builder: (_, __) => const AdminSettingsScreen()),
      GoRoute(path: '/admin/more', builder: (_, __) => const AdminMoreScreen()),
    ],
  );
});
