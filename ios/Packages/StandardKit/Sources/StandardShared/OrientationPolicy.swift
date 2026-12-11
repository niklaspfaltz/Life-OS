/// Lets one screen (standby) turn an iPhone sideways while the rest of STANDARD stays
/// upright. The app delegate reads it in `supportedInterfaceOrientationsFor`.
@MainActor
public enum OrientationPolicy {
    public static var allowsLandscape = false
}
