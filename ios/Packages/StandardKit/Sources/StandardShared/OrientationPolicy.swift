import UIKit

/// Lets one screen (standby) turn an iPhone sideways while the rest of STANDARD stays
/// upright. The app delegate and standby's own screen read it.
@MainActor
public enum OrientationPolicy {
    public static var allowsLandscape = false
    /// Standby asked for sideways only (Settings → Standby → Always landscape), so it turns
    /// even with Portrait Orientation Lock on.
    public static var landscapeOnly = false

    /// What an iPhone may show now; iPad turns freely.
    public static var mask: UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        if landscapeOnly { return .landscape }
        return allowsLandscape ? .allButUpsideDown : .portrait
    }
}
