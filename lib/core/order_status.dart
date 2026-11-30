enum OrderStatus {
  paid,
  packed,
  shipped,
  delivered,
  cancelled;

  OrderStatus? get next => switch (this) {
    paid => packed,
    packed => shipped,
    shipped => delivered,
    delivered || cancelled => null,
  };

  /// Statuses reached so far, oldest first: paid up to this one; a cancelled Order is [paid, cancelled].
  List<OrderStatus> get timeline => this == cancelled
      ? const [paid, cancelled]
      : [
          for (final s in values)
            if (s != cancelled && s.index <= index) s,
        ];

  bool get canCustomerCancel => this == paid || this == packed;

  bool get canAdminCancel => this == paid || this == packed || this == shipped;
}
