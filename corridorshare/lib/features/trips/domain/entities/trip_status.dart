/// Lifecycle status of a traveller's trip.
enum TripStatus {
  open,
  full,
  expired,
  cancelled,
  completed;

  bool canTransitionTo(TripStatus next) {
    if (this == next) return true;
    switch (this) {
      case TripStatus.open:
        return next == TripStatus.full ||
            next == TripStatus.expired ||
            next == TripStatus.completed ||
            next == TripStatus.cancelled;
      case TripStatus.full:
        return next == TripStatus.open ||
            next == TripStatus.expired ||
            next == TripStatus.completed ||
            next == TripStatus.cancelled;
      case TripStatus.expired:
      case TripStatus.completed:
      case TripStatus.cancelled:
        return false;
    }
  }

  bool get isTerminal =>
      this == TripStatus.expired ||
      this == TripStatus.completed ||
      this == TripStatus.cancelled;
}
