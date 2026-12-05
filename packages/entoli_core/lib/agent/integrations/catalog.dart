import "integration.dart";
import "location/location_integration.dart";

/// Every integration this build knows, whichever this device runs: what an
/// agent's editor offers and writes its list against, so a list saved on a
/// device without one still grants it where one runs.
const List<IntegrationKind> integrationKinds = [locationKind];
