/// Status lifecycle for an Offer negotiated between sender and traveller (Part 1.4).
enum OfferStatus {
  proposed,
  accepted,
  rejected,
  superseded,
  outdated,
  closed,
  expired,

  // Legacy compatibility states (mapped to proposed)
  pendingTraveller,
  pendingSender,
  cancelled;

  bool get isTerminal =>
      this == OfferStatus.accepted ||
      this == OfferStatus.rejected ||
      this == OfferStatus.superseded ||
      this == OfferStatus.outdated ||
      this == OfferStatus.closed ||
      this == OfferStatus.expired ||
      this == OfferStatus.cancelled;

  bool get isActionable =>
      this == OfferStatus.proposed ||
      this == OfferStatus.pendingTraveller ||
      this == OfferStatus.pendingSender;

  bool canTransitionTo(OfferStatus next) {
    if (this == next) return true;
    if (isTerminal) return false;
    return true;
  }
}
