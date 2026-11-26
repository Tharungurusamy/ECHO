import AppKit
import CoreGraphics

/// Centralized proportions, dimensions, stroke weights, and color palette for ECHO's character rig.
public struct CharacterAppearanceConfiguration: Sendable, Equatable {
    // Overall logical rig canvas used for uniform scene fitting
    public let canonicalExtent: CGFloat

    // Head & face dimensions (logical points)
    public let headSize: CGSize
    public let headCornerRadius: CGFloat
    public let visorSize: CGSize
    public let visorCornerRadius: CGFloat
    public let eyeSize: CGSize
    public let eyeSpacing: CGFloat
    public let eyeVerticalOffset: CGFloat
    public let mouthWidth: CGFloat
    public let mouthVerticalOffset: CGFloat
    public let neckOffsetY: CGFloat
    public let headCenterAboveNeckY: CGFloat

    // Torso & limb dimensions (logical points)
    public let torsoSize: CGSize
    public let torsoCornerRadius: CGFloat
    public let chestCoreRadius: CGFloat
    public let armSize: CGSize
    public let armShoulderOffset: CGPoint
    public let legSize: CGSize
    public let legHipOffset: CGPoint

    // Grounding shadow
    public let shadowSize: CGSize
    public let shadowOffsetY: CGFloat
    public let shadowAlpha: CGFloat

    // Stroke & scale
    public let strokeWidth: CGFloat
    public let characterScale: CGFloat

    // Restrained high-contrast palette (stored as sRGB RGBA components for Sendable safety)
    public let shellRed: CGFloat
    public let shellGreen: CGFloat
    public let shellBlue: CGFloat
    public let visorRed: CGFloat
    public let visorGreen: CGFloat
    public let visorBlue: CGFloat
    public let accentRed: CGFloat
    public let accentGreen: CGFloat
    public let accentBlue: CGFloat
    public let limbRed: CGFloat
    public let limbGreen: CGFloat
    public let limbBlue: CGFloat
    public let outlineAlpha: CGFloat

    public init(
        canonicalExtent: CGFloat = 170,
        headSize: CGSize = CGSize(width: 66, height: 52),
        headCornerRadius: CGFloat = 22,
        visorSize: CGSize = CGSize(width: 52, height: 32),
        visorCornerRadius: CGFloat = 14,
        eyeSize: CGSize = CGSize(width: 8, height: 11),
        eyeSpacing: CGFloat = 20,
        eyeVerticalOffset: CGFloat = 2,
        mouthWidth: CGFloat = 14,
        mouthVerticalOffset: CGFloat = -7.5,
        neckOffsetY: CGFloat = 21,
        headCenterAboveNeckY: CGFloat = 27,
        torsoSize: CGSize = CGSize(width: 48, height: 44),
        torsoCornerRadius: CGFloat = 18,
        chestCoreRadius: CGFloat = 5.5,
        armSize: CGSize = CGSize(width: 12, height: 32),
        armShoulderOffset: CGPoint = CGPoint(x: 31, y: 14),
        legSize: CGSize = CGSize(width: 14, height: 28),
        legHipOffset: CGPoint = CGPoint(x: 12, y: -20),
        shadowSize: CGSize = CGSize(width: 72, height: 14),
        shadowOffsetY: CGFloat = -66,
        shadowAlpha: CGFloat = 0.22,
        strokeWidth: CGFloat = 2.0,
        characterScale: CGFloat = 1.0,
        shellRed: CGFloat = 0.16,
        shellGreen: CGFloat = 0.22,
        shellBlue: CGFloat = 0.32,
        visorRed: CGFloat = 0.07,
        visorGreen: CGFloat = 0.10,
        visorBlue: CGFloat = 0.16,
        accentRed: CGFloat = 0.45,
        accentGreen: CGFloat = 0.90,
        accentBlue: CGFloat = 0.98,
        limbRed: CGFloat = 0.23,
        limbGreen: CGFloat = 0.31,
        limbBlue: CGFloat = 0.44,
        outlineAlpha: CGFloat = 0.88
    ) {
        self.canonicalExtent = max(80, canonicalExtent)
        self.headSize = headSize
        self.headCornerRadius = headCornerRadius
        self.visorSize = visorSize
        self.visorCornerRadius = visorCornerRadius
        self.eyeSize = eyeSize
        self.eyeSpacing = eyeSpacing
        self.eyeVerticalOffset = eyeVerticalOffset
        self.mouthWidth = mouthWidth
        self.mouthVerticalOffset = mouthVerticalOffset
        self.neckOffsetY = neckOffsetY
        self.headCenterAboveNeckY = headCenterAboveNeckY
        self.torsoSize = torsoSize
        self.torsoCornerRadius = torsoCornerRadius
        self.chestCoreRadius = chestCoreRadius
        self.armSize = armSize
        self.armShoulderOffset = armShoulderOffset
        self.legSize = legSize
        self.legHipOffset = legHipOffset
        self.shadowSize = shadowSize
        self.shadowOffsetY = shadowOffsetY
        self.shadowAlpha = min(max(0, shadowAlpha), 0.6)
        self.strokeWidth = max(0.5, strokeWidth)
        self.characterScale = min(max(0.25, characterScale), 3.0)
        self.shellRed = shellRed
        self.shellGreen = shellGreen
        self.shellBlue = shellBlue
        self.visorRed = visorRed
        self.visorGreen = visorGreen
        self.visorBlue = visorBlue
        self.accentRed = accentRed
        self.accentGreen = accentGreen
        self.accentBlue = accentBlue
        self.limbRed = limbRed
        self.limbGreen = limbGreen
        self.limbBlue = limbBlue
        self.outlineAlpha = outlineAlpha
    }

    public var shellColor: NSColor {
        NSColor(srgbRed: shellRed, green: shellGreen, blue: shellBlue, alpha: 1.0)
    }

    public var visorColor: NSColor {
        NSColor(srgbRed: visorRed, green: visorGreen, blue: visorBlue, alpha: 1.0)
    }

    public var accentColor: NSColor {
        NSColor(srgbRed: accentRed, green: accentGreen, blue: accentBlue, alpha: 1.0)
    }

    public var limbColor: NSColor {
        NSColor(srgbRed: limbRed, green: limbGreen, blue: limbBlue, alpha: 1.0)
    }

    public var outlineColor: NSColor {
        NSColor(srgbRed: 0.86, green: 0.92, blue: 0.98, alpha: outlineAlpha)
    }

    public var shadowColor: NSColor {
        NSColor(srgbRed: 0.04, green: 0.06, blue: 0.10, alpha: shadowAlpha)
    }
}
