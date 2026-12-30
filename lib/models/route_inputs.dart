/// Session inputs that belong to one trip. Never persist measured fuel or
/// manual wind in the aircraft record. Ordinary waypoint edits keep them.
class RouteInputs {
  String departure = '';
  String direction = '', speed = '', source = '';
  DateTime? editedUtc;
  bool useWind = false;
  int departureRevision = 0, windRevision = 0;

  void clearDeparture() {
    departure = '';
    departureRevision++;
  }

  void resetTrip() {
    clearDeparture();
    direction = speed = source = '';
    editedUtc = null;
    useWind = false;
    windRevision++;
  }
}
