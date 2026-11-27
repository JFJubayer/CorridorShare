/// Transport medium used for a traveller's trip.
enum TripMedium {
  bus,
  train,
  plane;

  String get displayName {
    switch (this) {
      case TripMedium.bus:
        return 'Bus';
      case TripMedium.train:
        return 'Train';
      case TripMedium.plane:
        return 'Plane';
    }
  }
}

