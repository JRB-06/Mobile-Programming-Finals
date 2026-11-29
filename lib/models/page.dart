/// Rows per page, for the Fakes and the real backend alike.
const pageSize = 20;

class Page<T> {
  const Page({required this.items, required this.page, required this.hasMore});

  final List<T> items;
  final int page;
  final bool hasMore;
}
