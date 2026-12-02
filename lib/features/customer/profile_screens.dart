import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/common.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/app_exception.dart';
import '../../core/card_validator.dart';
import '../../core/order_math.dart';
import '../../core/order_status.dart';
import '../../data/providers.dart';
import '../../models/account.dart';

const _bannedText = 'Your account is suspended. You can browse but not buy.';

class _BannedNotice extends StatelessWidget {
  const _BannedNotice();

  @override
  Widget build(BuildContext context) => Container(
        color: LphColors.cancelled,
        padding: const EdgeInsets.all(12),
        child: const Text(_bannedText, style: TextStyle(color: Colors.white)),
      );
}

Future<void> _guard(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } on AppException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider).value;
    final banned = user?.isBanned ?? false;
    return CustomerScaffold(
      title: 'Profile',
      index: 1,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
        children: [
          if (banned) const _BannedNotice(),
          CircleAvatar(
            radius: 40,
            backgroundColor: LphColors.placeholder,
            backgroundImage:
                user?.avatarUrl != null && user!.avatarUrl!.isNotEmpty
                    ? NetworkImage(user.avatarUrl!)
                    : null,
            child: user?.avatarUrl == null || user!.avatarUrl!.isEmpty
                ? Text(_initials(user?.fullName ?? ''))
                : null,
          ),
          const SizedBox(height: 12),
          Text(user?.fullName ?? '',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Text(user?.email ?? '', style: const TextStyle(color: LphColors.muted)),
          const SizedBox(height: 20),
          _menuTile(context, 'Edit profile', '/profile/edit'),
          _menuTile(context, 'My Orders', '/orders'),
          _menuTile(context, 'Addresses', '/addresses'),
          _menuTile(context, 'Cards', '/cards'),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.logout, color: LphColors.cancelled),
            title: const Text('Log out'),
            onTap: () => _guard(context, () async {
              await ref.read(authRepositoryProvider).signOut();
              if (context.mounted) context.go('/auth/login');
            }),
          ),
        ],
      ),
    );
  }

  Widget _menuTile(BuildContext context, String label, String path) => ListTile(
        title: Text(label),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.go(path),
      );

  String _initials(String name) => name
      .split(' ')
      .where((part) => part.isNotEmpty)
      .take(2)
      .map((part) => part[0].toUpperCase())
      .join();
}

class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  File? _avatar;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final user = ref.read(currentUserProvider).value;
    _name.text = user?.fullName ?? '';
    _phone.text = user?.phone ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final image = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (image != null && mounted) setState(() => _avatar = File(image.path));
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await ref.read(accountRepositoryProvider).updateProfile(
            fullName: _name.text.trim(),
            phone: _phone.text.trim().isEmpty ? null : _phone.text.trim(),
            avatar: _avatar,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile saved')),
        );
        popOrGo(context, '/profile');
      }
    } on AppException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = ref.watch(currentUserProvider).value?.email ?? '';
    return CustomerScaffold(
      title: 'Edit profile',
      index: 1,
      showBack: true,
      body: MaxWidth(child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: GestureDetector(
              onTap: _pickAvatar,
              child: CircleAvatar(
                radius: 44,
                backgroundColor: LphColors.placeholder,
                backgroundImage: _avatar != null
                    ? FileImage(_avatar!)
                    : null,
                child: _avatar == null ? const Icon(Icons.person, size: 40) : null,
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Center(
            child: Text('Tap to change photo',
                style: TextStyle(color: LphColors.blue, fontSize: 11)),
          ),
          const SizedBox(height: 16),
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Full name')),
          const SizedBox(height: 12),
          TextField(controller: _phone, decoration: const InputDecoration(labelText: 'Phone')),
          const SizedBox(height: 12),
          TextField(
            decoration: InputDecoration(labelText: 'Email', hintText: email),
            enabled: false,
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(_busy ? 'Saving…' : 'Save'),
          ),
        ],
      )),
    );
  }
}

class MyOrdersScreen extends ConsumerStatefulWidget {
  const MyOrdersScreen({super.key});

  @override
  ConsumerState<MyOrdersScreen> createState() => _MyOrdersScreenState();
}

class _MyOrdersScreenState extends ConsumerState<MyOrdersScreen> {
  OrderStatus? _filter;

  @override
  Widget build(BuildContext context) {
    final orders = ref.watch(orderListProvider(_filter));
    return CustomerScaffold(
      title: 'My Orders',
      index: 1,
      showBack: true,
      body: Column(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilterChip(
                  label: const Text('All'),
                  selected: _filter == null,
                  onSelected: (_) => setState(() => _filter = null),
                ),
                ...OrderStatus.values.map(
                  (status) => Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: FilterChip(
                      label: Text(_statusName(status)),
                      selected: _filter == status,
                      onSelected: (_) => setState(() => _filter = status),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: AsyncState(
              value: orders,
              retry: () => ref.invalidate(orderListProvider(_filter)),
              builder: (page) {
                if (page.items.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('No orders yet'),
                        TextButton(
                          onPressed: () => context.go('/home'),
                          child: const Text('Browse medicines'),
                        ),
                      ],
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: page.items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final order = page.items[i];
                    return Card(
                      child: ListTile(
                        title: Text('#${order.id.substring(0, 8).toUpperCase()}'),
                        subtitle: Text(
                          '${formatDate(order.createdAt)} · ${order.total.format()}',
                        ),
                        trailing: StatusChip(status: order.status),
                        onTap: () => context.go('/orders/${order.id}'),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

String _statusName(OrderStatus status) => switch (status) {
      OrderStatus.paid => 'Paid',
      OrderStatus.packed => 'Packed',
      OrderStatus.shipped => 'Shipped',
      OrderStatus.delivered => 'Delivered',
      OrderStatus.cancelled => 'Cancelled',
    };

class OrderDetailScreen extends ConsumerWidget {
  const OrderDetailScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = GoRouterState.of(context).pathParameters['orderId'] ?? '';
    final detail = ref.watch(orderDetailProvider(id));
    final banned = ref.watch(currentUserProvider).value?.isBanned ?? false;
    return CustomerScaffold(
      title: 'Order detail',
      index: 1,
      showBack: true,
      body: AsyncState(
        value: detail,
        retry: () => ref.invalidate(orderDetailProvider(id)),
        builder: (value) {
          final order = value.order;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (banned) const _BannedNotice(),
              Text('Order #${order.id.substring(0, 8).toUpperCase()}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              Text(formatDate(order.createdAt),
                  style: const TextStyle(color: LphColors.muted, fontSize: 12)),
              const SizedBox(height: 12),
              const Text('Status', style: TextStyle(fontWeight: FontWeight.w600)),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final status in value.timeline)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: StatusChip(status: status),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const Text('Items', style: TextStyle(fontWeight: FontWeight.w600)),
              ...value.items.map(
                (item) => Card(
                  child: ListTile(
                    title: Text(item.productName),
                    subtitle: Text(
                      '${item.pharmacistName} · ${item.variantLabel} × ${item.qty}',
                    ),
                    trailing: value.reviewableItemIds.contains(item.id)
                        ? (banned
                            ? null
                            : TextButton(
                            onPressed: () => context.go(
                              '/reviews/${item.id}',
                              extra: {
                                'product': item.productName,
                                'variant': item.variantLabel,
                              },
                            ),
                            child: const Text('Write review'),
                          ))
                        : order.status == OrderStatus.delivered
                            ? const Text('Reviewed', style: TextStyle(fontSize: 11))
                            : null,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              PriceSummary(
                quote: OrderQuote(
                  subtotal: order.subtotal,
                  shippingFee: order.shippingFee,
                  total: order.total,
                ),
              ),
              const SizedBox(height: 8),
              if (value.shippingAddress != null)
                Text('Ship to: ${value.shippingAddress!.label}, ${value.shippingAddress!.city}'),
              if (order.cardLast4 != null)
                Text('Paid with ••••${order.cardLast4}',
                    style: const TextStyle(color: LphColors.muted)),
              if (order.status.canCustomerCancel)
                TextButton(
                  onPressed: () => _guard(context, () async {
                    await ref.read(orderRepositoryProvider).cancel(order.id);
                    ref.invalidate(orderDetailProvider(order.id));
                  }),
                  child: const Text('Cancel order',
                      style: TextStyle(color: LphColors.cancelled)),
                ),
            ],
          );
        },
      ),
    );
  }
}

class WriteReviewScreen extends ConsumerStatefulWidget {
  const WriteReviewScreen({super.key});

  @override
  ConsumerState<WriteReviewScreen> createState() => _WriteReviewScreenState();
}

class _WriteReviewScreenState extends ConsumerState<WriteReviewScreen> {
  int _rating = 5;
  final _comment = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final itemId = GoRouterState.of(context).pathParameters['orderItemId'] ?? '';
    final extra = GoRouterState.of(context).extra;
    final labels = extra is Map ? extra : const {};
    final banned = ref.watch(currentUserProvider).value?.isBanned ?? false;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => popOrGo(context, '/orders')),
        title: const Text('Write review'),
      ),
      body: banned
          ? const Padding(padding: EdgeInsets.all(16), child: _BannedNotice())
          : MaxWidth(child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('${labels['product'] ?? 'Product'}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          Text('${labels['variant'] ?? ''}',
              style: const TextStyle(color: LphColors.muted)),
          const SizedBox(height: 20),
          const Text('Your rating', style: TextStyle(fontWeight: FontWeight.w600)),
          Row(
            children: List.generate(
              5,
              (i) => IconButton(
                icon: Icon(
                  i < _rating ? Icons.star : Icons.star_border,
                  color: LphColors.yellow,
                ),
                onPressed: () => setState(() => _rating = i + 1),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _comment,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Comment', hintText: 'Tell us what you think'),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy
                ? null
                : () async {
                    setState(() => _busy = true);
                    try {
                      await ref.read(orderRepositoryProvider).review(
                            itemId,
                            rating: _rating,
                            comment: _comment.text.trim().isEmpty
                                ? null
                                : _comment.text.trim(),
                          );
                      // Only the order item id is known here, so drop every cached detail.
                      ref.invalidate(orderDetailProvider);
                      ref.invalidate(orderListProvider);
                      ref.invalidate(productReviewsPageProvider);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Thanks for your review')),
                        );
                        popOrGo(context, '/orders');
                      }
                    } on AppException catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(e.message)));
                      }
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
            child: const Text('Submit'),
          ),
        ],
      )),
    );
  }
}

class AddressesScreen extends ConsumerWidget {
  const AddressesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final addresses = ref.watch(addressesProvider);
    return CustomerScaffold(
      title: 'Addresses',
      index: 1,
      showBack: true,
      body: AsyncState(
        value: addresses,
        retry: () => ref.invalidate(addressesProvider),
        builder: (list) {
          if (list.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('No saved addresses'),
                  TextButton(
                    onPressed: () => context.go('/addresses/new'),
                    child: const Text('Add address'),
                  ),
                ],
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              ...list.map(
                (address) => Card(
                  child: ListTile(
                    title: Text(address.label),
                    subtitle: Text(
                      '${address.line1}, ${address.city}, ${address.province} ${address.postalCode}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (address.isDefault) const Text('Default'),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, color: LphColors.cancelled),
                          onPressed: () => _guard(context, () async {
                            await ref.read(accountRepositoryProvider).deleteAddress(address.id);
                            ref.invalidate(addressesProvider);
                          }),
                        ),
                      ],
                    ),
                    onTap: () => context.go('/addresses/${address.id}', extra: address),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => context.go('/addresses/new'),
                child: const Text('Add address'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class AddressEditorScreen extends ConsumerStatefulWidget {
  const AddressEditorScreen({super.key});

  @override
  ConsumerState<AddressEditorScreen> createState() => _AddressEditorScreenState();
}

class _AddressEditorScreenState extends ConsumerState<AddressEditorScreen> {
  final _label = TextEditingController();
  final _line1 = TextEditingController();
  final _line2 = TextEditingController();
  final _city = TextEditingController();
  final _province = TextEditingController();
  final _postal = TextEditingController();
  bool _isDefault = false;
  bool _busy = false;

  bool _seeded = false;

  // GoRouterState.of depends on an inherited widget, so it cannot run in initState.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_seeded) return;
    _seeded = true;
    final extra = GoRouterState.of(context).extra;
    if (extra is Address) {
      _label.text = extra.label;
      _line1.text = extra.line1;
      _line2.text = extra.line2 ?? '';
      _city.text = extra.city;
      _province.text = extra.province;
      _postal.text = extra.postalCode;
      _isDefault = extra.isDefault;
    }
  }

  @override
  void dispose() {
    _label.dispose();
    _line1.dispose();
    _line2.dispose();
    _city.dispose();
    _province.dispose();
    _postal.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final id = GoRouterState.of(context).pathParameters['addressId'];
    try {
      await ref.read(accountRepositoryProvider).saveAddress(
            AddressInput(
              id: id,
              label: _label.text.trim(),
              line1: _line1.text.trim(),
              line2: _line2.text.trim().isEmpty ? null : _line2.text.trim(),
              city: _city.text.trim(),
              province: _province.text.trim(),
              postalCode: _postal.text.trim(),
              isDefault: _isDefault,
            ),
          );
      if (mounted) {
        ref.invalidate(addressesProvider);
        popOrGo(context, '/addresses');
      }
    } on AppException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => CustomerScaffold(
        title: 'Add/Edit address',
        index: 1,
        showBack: true,
        body: MaxWidth(child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(controller: _label, decoration: const InputDecoration(labelText: 'Label')),
            const SizedBox(height: 10),
            TextField(controller: _line1, decoration: const InputDecoration(labelText: 'Line 1')),
            const SizedBox(height: 10),
            TextField(controller: _line2, decoration: const InputDecoration(labelText: 'Line 2')),
            const SizedBox(height: 10),
            TextField(controller: _city, decoration: const InputDecoration(labelText: 'City')),
            const SizedBox(height: 10),
            TextField(controller: _province, decoration: const InputDecoration(labelText: 'Province')),
            const SizedBox(height: 10),
            TextField(
              controller: _postal,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Postal code'),
            ),
            const SizedBox(height: 10),
            TextField(
              enabled: false,
              decoration: const InputDecoration(labelText: 'Country', hintText: 'Philippines'),
            ),
            SwitchListTile(
              title: const Text('Set as default'),
              value: _isDefault,
              onChanged: (value) => setState(() => _isDefault = value),
            ),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: Text(_busy ? 'Saving…' : 'Save'),
            ),
          ],
        )),
      );
}

class CardsScreen extends ConsumerWidget {
  const CardsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cards = ref.watch(cardsProvider);
    return CustomerScaffold(
      title: 'Cards',
      index: 1,
      showBack: true,
      body: AsyncState(
        value: cards,
        retry: () => ref.invalidate(cardsProvider),
        builder: (list) {
          if (list.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('No saved cards'),
                  TextButton(
                    onPressed: () => context.go('/cards/new'),
                    child: const Text('Add card'),
                  ),
                ],
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              ...list.map(
                (card) => Card(
                  child: ListTile(
                    title: Text(
                      '${card.brand.name.toUpperCase()} •••• ${card.last4}',
                    ),
                    subtitle: Text(
                      'Expires ${card.expMonth.toString().padLeft(2, '0')}/${(card.expYear % 100).toString().padLeft(2, '0')}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (card.isDefault) const Text('Default'),
                        if (!card.isDefault)
                          TextButton(
                            onPressed: () => _guard(context, () async {
                              await ref.read(accountRepositoryProvider).setDefaultCard(card.id);
                              ref.invalidate(cardsProvider);
                            }),
                            child: const Text('Make default'),
                          ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, color: LphColors.cancelled),
                          onPressed: () => _guard(context, () async {
                            await ref.read(accountRepositoryProvider).deleteCard(card.id);
                            ref.invalidate(cardsProvider);
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => context.go('/cards/new'),
                child: const Text('Add card'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class AddCardScreen extends ConsumerStatefulWidget {
  const AddCardScreen({super.key});

  @override
  ConsumerState<AddCardScreen> createState() => _AddCardScreenState();
}

class _AddCardScreenState extends ConsumerState<AddCardScreen> {
  final _number = TextEditingController();
  final _month = TextEditingController();
  final _year = TextEditingController();
  final _cvv = TextEditingController();
  final _touched = <CardField>{};
  final _numberFocus = FocusNode();
  bool _numberBlurred = false;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _numberFocus.addListener(() {
      if (!_numberFocus.hasFocus && _number.text.isNotEmpty) {
        setState(() => _numberBlurred = true);
      }
    });
  }

  @override
  void dispose() {
    _numberFocus.dispose();
    _number.dispose();
    _month.dispose();
    _year.dispose();
    _cvv.dispose();
    super.dispose();
  }

  int get _m => int.tryParse(_month.text.trim()) ?? 0;
  int get _y => int.tryParse(_year.text.trim()) ?? 0;

  CardCheck get _check => checkCard(_number.text, _m, _y, _cvv.text.trim());

  /// Shown under [field] once it has been edited, if the validator blames it.
  String? _errorFor(CardField field) {
    final check = _check;
    if (check is! CardInvalid || check.field != field || !_touched.contains(field)) {
      return null;
    }
    // Hold the message back until the user could plausibly be done with the field.
    final ready = switch (field) {
      CardField.number =>
        _numberBlurred || _number.text.replaceAll(RegExp(r'[ -]'), '').length >= 13,
      CardField.expiry => _month.text.trim().isNotEmpty && _year.text.trim().length >= 2,
      CardField.cvv => true,
    };
    return ready ? check.message : null;
  }

  CardBrand? get _brand => detectBrand(_number.text.replaceAll(RegExp(r'[ -]'), ''));

  void _edited(CardField field) => setState(() {
        _touched.add(field);
        _error = null;
      });

  Future<void> _save() async {
    if (_check is! CardValid) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(accountRepositoryProvider).addCard(
            CardInput(
              number: _number.text,
              expMonth: _m,
              expYear: _y,
              cvv: _cvv.text.trim(),
            ),
          );
      if (mounted) {
        ref.invalidate(cardsProvider);
        popOrGo(context, '/cards');
      }
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final brand = _brand;
    return CustomerScaffold(
      title: 'Add card',
      index: 1,
      showBack: true,
      body: MaxWidth(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _number,
              focusNode: _numberFocus,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(19),
              ],
              onChanged: (_) => _edited(CardField.number),
              decoration: InputDecoration(
                labelText: 'Card number',
                errorText: _errorFor(CardField.number),
                suffixText: brand?.name.toUpperCase(),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _month,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(2),
                    ],
                    onChanged: (_) => _edited(CardField.expiry),
                    decoration: InputDecoration(
                      labelText: 'MM',
                      errorText: _errorFor(CardField.expiry),
                      errorMaxLines: 2,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _year,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(2),
                    ],
                    onChanged: (_) => _edited(CardField.expiry),
                    decoration: const InputDecoration(labelText: 'YY'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _cvv,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    onChanged: (_) => _edited(CardField.cvv),
                    decoration: InputDecoration(
                      labelText: 'CVV',
                      errorText: _errorFor(CardField.cvv),
                      errorMaxLines: 2,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Mock payments only. Only the last 4 digits are saved.',
              style: TextStyle(fontSize: 11, color: LphColors.muted),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: const TextStyle(color: LphColors.cancelled)),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy || _check is! CardValid ? null : _save,
              child: Text(_busy ? 'Saving…' : 'Save card'),
            ),
          ],
        ),
      ),
    );
  }
}
