/// Deal lifecycle status tracking (Part 1.6).
///
/// Flow: agreed → escrowed → pickedUp → delivered → released
/// Exits: expired, cancelled, refunded, disputed
enum DealStatus {
  agreed,
  escrowed,
  pickedUp,
  delivered,
  released,
  expired,
  cancelled,
  refunded,
  disputed;

  bool get isTerminal =>
      this == DealStatus.released ||
      this == DealStatus.expired ||
      this == DealStatus.cancelled ||
      this == DealStatus.refunded;

  bool get canDispute =>
      this == DealStatus.escrowed ||
      this == DealStatus.pickedUp ||
      this == DealStatus.delivered;

  bool get canCancel =>
      this == DealStatus.agreed || this == DealStatus.escrowed;
}
