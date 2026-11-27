/// Lifecycle status of a sender's parcel.
enum ParcelStatus {
  open,
  matched,
  inTransit,
  delivered,
  cancelled,
  expired,
  disputed;

  bool canTransitionTo(ParcelStatus next) {
    if (this == next) return true;
    switch (this) {
      case ParcelStatus.open:
        return next == ParcelStatus.matched ||
            next == ParcelStatus.expired ||
            next == ParcelStatus.cancelled;
      case ParcelStatus.matched:
        return next == ParcelStatus.open ||
            next == ParcelStatus.inTransit ||
            next == ParcelStatus.cancelled ||
            next == ParcelStatus.disputed;
      case ParcelStatus.inTransit:
        return next == ParcelStatus.delivered || next == ParcelStatus.disputed;
      case ParcelStatus.disputed:
        return next == ParcelStatus.delivered || next == ParcelStatus.cancelled;
      case ParcelStatus.delivered:
      case ParcelStatus.cancelled:
      case ParcelStatus.expired:
        return false;
    }
  }

  bool get isTerminal =>
      this == ParcelStatus.delivered ||
      this == ParcelStatus.cancelled ||
      this == ParcelStatus.expired;
}
