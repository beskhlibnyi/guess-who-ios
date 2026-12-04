import SwiftUI

struct AliasHomeBackgroundView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // One unit advances material by one visible run; two units complete the loop.
    @State private var loopOffset = 0.0
    @State private var dragStartOffset = 0.0
    @State private var lastDragTranslation: CGFloat = 0
    @State private var lastDragTime: Date?
    @State private var loopVelocity = 0.0
    @State private var isDraggingRibbon = false
    @State private var inertiaTask: Task<Void, Never>?
    @State private var deformedRun: AliasHomeRibbonShape.Kind?
    @State private var grabProgress = 0.0
    @State private var grabTangent = CGVector(dx: 0, dy: 1)
    @State private var grabNormal = CGVector(dx: -1, dy: 0)
    @State private var ribbonDeflection: CGFloat = 0
    @State private var elasticityTask: Task<Void, Never>?
    @State private var grabbedMaterialSection: Int?
    @State private var catchHapticTrigger = 0
    @State private var releaseHapticTrigger = 0
    @State private var seamHapticTrigger = 0
    @State private var motionHapticStep = 0
    @State private var motionHapticTrigger = 0

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                StudioTheme.homeCanvas
                    .allowsHitTesting(false)

                PaperGrain()
                    .stroke(StudioTheme.paperInk.opacity(0.012), lineWidth: 0.45)
                    .allowsHitTesting(false)

                ribbon(kind: .leftRun, in: geometry.size)

                ribbon(kind: .rightRun, in: geometry.size)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .sensoryFeedback(
            .impact(weight: .medium, intensity: 0.58),
            trigger: catchHapticTrigger
        )
        .sensoryFeedback(
            .impact(weight: .medium, intensity: 0.46),
            trigger: releaseHapticTrigger
        )
        .sensoryFeedback(.selection, trigger: seamHapticTrigger)
        .sensoryFeedback(.selection, trigger: motionHapticTrigger)
        .onDisappear {
            stopInertia()
            stopElasticity()
        }
    }

    private func ribbon(
        kind: AliasHomeRibbonShape.Kind,
        in size: CGSize
    ) -> some View {
        let deformation = ribbonDeformation(for: kind)

        return AliasHomeRibbonMaterialLayer(
            kind: kind,
            loopOffset: loopOffset,
            deformation: deformation
        )
            .overlay {
                GeometryReader { textureGeometry in
                    Image("RibbonPaperTexture")
                        .resizable(resizingMode: .tile)
                        .frame(
                            width: textureGeometry.size.width,
                            height: textureGeometry.size.height + 512
                        )
                        .brightness(-0.12)
                        .contrast(3.0)
                        .blendMode(.overlay)
                        .opacity(0.78)
                        .offset(
                            y: -256 + textureOffset(
                                for: kind,
                                runLength: textureGeometry.size.height
                            )
                        )
                }
                .mask(
                    AliasHomeRibbonDeformedShape(
                        kind: kind,
                        loopOffset: loopOffset,
                        deformation: deformation
                    )
                )
            }
            .compositingGroup()
            .contentShape(
                AliasHomeRibbonHitShape(
                    kind: kind,
                    loopOffset: loopOffset,
                    deformation: deformation
                )
            )
            .onLongPressGesture(
                minimumDuration: .infinity,
                maximumDistance: .infinity,
                perform: {},
                onPressingChanged: handleRibbonPressing
            )
            .simultaneousGesture(ribbonDragGesture(for: kind, in: size))
    }

    private func ribbonDeformation(
        for kind: AliasHomeRibbonShape.Kind
    ) -> AliasRibbonDeformation? {
        guard deformedRun == kind, abs(ribbonDeflection) > 0.01 else { return nil }
        return AliasRibbonDeformation(
            progress: grabProgress,
            normal: grabNormal,
            amount: ribbonDeflection
        )
    }

    private func normalizedLoopOffset(_ offset: Double) -> Double {
        let remainder = offset.truncatingRemainder(dividingBy: 2)
        return remainder >= 0 ? remainder : remainder + 2
    }

    private func textureOffset(
        for kind: AliasHomeRibbonShape.Kind,
        runLength: CGFloat
    ) -> CGFloat {
        let travelDirection = kind == .leftRun ? 1.0 : -1.0
        let textureTileLength = 256.0
        let repeatsAroundLoop = max(
            (Double(runLength) * 2 / textureTileLength).rounded(),
            1
        )
        let texturePointsPerRun = repeatsAroundLoop * textureTileLength / 2
        let displacement = travelDirection * loopOffset * texturePointsPerRun
        let remainder = displacement.truncatingRemainder(
            dividingBy: textureTileLength
        )
        return CGFloat(remainder >= 0 ? remainder : remainder + textureTileLength)
    }

    private func handleRibbonPressing(_ isPressing: Bool) {
        guard isPressing, inertiaTask != nil else { return }
        stopInertia()
        catchHapticTrigger += 1
    }

    private func ribbonDragGesture(
        for kind: AliasHomeRibbonShape.Kind,
        in size: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { gesture in
                if !isDraggingRibbon {
                    stopInertia()
                    stopElasticity()

                    let geometry = AliasRibbonGeometry(
                        kind: kind,
                        rect: CGRect(origin: .zero, size: size),
                        loopOffset: loopOffset
                    )
                    let interaction = geometry.interaction(at: gesture.startLocation)
                    let direction = kind == .leftRun ? 1.0 : -1.0

                    isDraggingRibbon = true
                    dragStartOffset = loopOffset
                    lastDragTranslation = 0
                    lastDragTime = gesture.time
                    loopVelocity = 0
                    deformedRun = kind
                    grabProgress = interaction.progress
                    grabTangent = CGVector(
                        dx: interaction.tangent.dx * direction,
                        dy: interaction.tangent.dy * direction
                    )
                    grabNormal = CGVector(dx: -grabTangent.dy, dy: grabTangent.dx)
                    ribbonDeflection = 0
                    motionHapticStep = ribbonMotionHapticStep
                    grabbedMaterialSection = materialSection(
                        for: kind,
                        at: grabProgress
                    )
                }

                let geometry = AliasRibbonGeometry(
                    kind: kind,
                    rect: CGRect(origin: .zero, size: size),
                    loopOffset: loopOffset
                )
                let runLength = max(geometry.totalLength, 1)
                let projectedTranslation = projection(
                    of: gesture.translation,
                    onto: grabTangent
                )
                loopOffset = dragStartOffset + (projectedTranslation / runLength)
                updateMotionHaptic()
                ribbonDeflection = CGFloat(
                    min(
                        max(
                            projection(of: gesture.translation, onto: grabNormal),
                            -8
                        ),
                        8
                    )
                )
                updateSeamHaptic(for: kind)

                if let previousTime = lastDragTime {
                    let elapsed = gesture.time.timeIntervalSince(previousTime)
                    if elapsed > 0.002, elapsed < 0.1 {
                        let delta = projectedTranslation - Double(lastDragTranslation)
                        let measuredVelocity = delta / runLength / elapsed
                        loopVelocity = (loopVelocity * 0.35) + (measuredVelocity * 0.65)
                    }
                }

                lastDragTranslation = CGFloat(projectedTranslation)
                lastDragTime = gesture.time
            }
            .onEnded { gesture in
                let releaseDelay = lastDragTime.map {
                    gesture.time.timeIntervalSince($0)
                } ?? .infinity
                let trackedVelocity = releaseDelay < 0.08 ? loopVelocity : 0
                let geometry = AliasRibbonGeometry(
                    kind: kind,
                    rect: CGRect(origin: .zero, size: size),
                    loopOffset: loopOffset
                )
                let runLength = max(geometry.totalLength, 1)
                let projectedDistance = projection(
                    of: CGSize(
                        width: gesture.predictedEndTranslation.width
                            - gesture.translation.width,
                        height: gesture.predictedEndTranslation.height
                            - gesture.translation.height
                    ),
                    onto: grabTangent
                )
                let projectedVelocity = projectedDistance / runLength / 0.1
                let releaseVelocity = abs(projectedVelocity) > abs(trackedVelocity)
                    ? projectedVelocity
                    : trackedVelocity

                isDraggingRibbon = false
                lastDragTranslation = 0
                lastDragTime = nil
                loopVelocity = 0
                grabbedMaterialSection = nil

                if abs(releaseVelocity) >= 0.10 {
                    releaseHapticTrigger += 1
                }
                startElasticityReturn()

                if reduceMotion || abs(releaseVelocity) < 0.04 {
                    loopOffset = normalizedLoopOffset(loopOffset)
                } else {
                    startInertia(initialVelocity: releaseVelocity)
                }
            }
    }

    private func projection(of translation: CGSize, onto vector: CGVector) -> Double {
        (Double(translation.width) * vector.dx)
            + (Double(translation.height) * vector.dy)
    }

    private func materialSection(
        for kind: AliasHomeRibbonShape.Kind,
        at progress: Double
    ) -> Int {
        Int(floor(AliasRibbonLoopMaterial.coordinate(
            for: kind,
            progress: progress,
            loopOffset: loopOffset
        )))
    }

    private func updateSeamHaptic(for kind: AliasHomeRibbonShape.Kind) {
        let section = materialSection(for: kind, at: grabProgress)
        if let grabbedMaterialSection, section != grabbedMaterialSection {
            seamHapticTrigger += 1
        }
        grabbedMaterialSection = section
    }

    private var ribbonMotionHapticStep: Int {
        Int(floor(loopOffset / 0.1))
    }

    private func updateMotionHaptic() {
        let step = ribbonMotionHapticStep
        guard step != motionHapticStep else { return }
        motionHapticStep = step
        motionHapticTrigger += 1
    }

    private func startInertia(initialVelocity: Double) {
        stopInertia()

        inertiaTask = Task { @MainActor in
            var velocity = min(max(initialVelocity, -4), 4)
            var previousTime = Date()

            while abs(velocity) >= 0.008 {
                do {
                    try await Task.sleep(for: .milliseconds(16))
                } catch {
                    return
                }

                let currentTime = Date()
                let elapsed = min(max(currentTime.timeIntervalSince(previousTime), 1 / 240), 0.05)
                previousTime = currentTime
                loopOffset += velocity * elapsed
                updateMotionHaptic()
                velocity *= exp(-0.90 * elapsed)
            }

            loopOffset = normalizedLoopOffset(loopOffset)
            inertiaTask = nil
        }
    }

    private func stopInertia() {
        inertiaTask?.cancel()
        inertiaTask = nil
    }

    private func startElasticityReturn() {
        stopElasticity()

        guard !reduceMotion, abs(ribbonDeflection) > 0.1 else {
            ribbonDeflection = 0
            deformedRun = nil
            return
        }

        elasticityTask = Task { @MainActor in
            var displacement = Double(ribbonDeflection)
            var velocity = 0.0
            var previousTime = Date()

            while abs(displacement) >= 0.05 || abs(velocity) >= 0.1 {
                do {
                    try await Task.sleep(for: .milliseconds(16))
                } catch {
                    return
                }

                let currentTime = Date()
                let elapsed = min(max(currentTime.timeIntervalSince(previousTime), 1 / 240), 0.05)
                previousTime = currentTime
                let acceleration = (-105 * displacement) - (15 * velocity)
                velocity += acceleration * elapsed
                displacement += velocity * elapsed
                ribbonDeflection = CGFloat(displacement)
            }

            ribbonDeflection = 0
            deformedRun = nil
            elasticityTask = nil
        }
    }

    private func stopElasticity() {
        elasticityTask?.cancel()
        elasticityTask = nil
    }
}

private struct AliasRibbonDeformation {
    let progress: Double
    let normal: CGVector
    let amount: CGFloat
}

private enum AliasRibbonLoopMaterial {
    struct Seam {
        let progress: Double
        let materialIndex: Int
    }

    static func coordinate(
        for kind: AliasHomeRibbonShape.Kind,
        progress: Double,
        loopOffset: Double
    ) -> Double {
        switch kind {
        case .leftRun:
            return progress - loopOffset
        case .rightRun:
            return 2 - progress - loopOffset
        }
    }

    static func color(at coordinate: Double) -> Color {
        normalized(coordinate) < 1
            ? StudioTheme.mustard
            : StudioTheme.vermilion
    }

    static func seams(
        for kind: AliasHomeRibbonShape.Kind,
        loopOffset: Double
    ) -> [Seam] {
        let start = coordinate(for: kind, progress: 0, loopOffset: loopOffset)
        let end = coordinate(for: kind, progress: 1, loopOffset: loopOffset)
        let direction = end - start
        let lower = Int(floor(min(start, end))) - 1
        let upper = Int(ceil(max(start, end))) + 1

        return (lower...upper).compactMap { materialIndex in
            let progress = (Double(materialIndex) - start) / direction
            guard progress > 0.000_1, progress < 0.999_9 else { return nil }
            return Seam(progress: progress, materialIndex: materialIndex)
        }
        .sorted { $0.progress < $1.progress }
    }

    private static func normalized(_ coordinate: Double) -> Double {
        let remainder = coordinate.truncatingRemainder(dividingBy: 2)
        return remainder >= 0 ? remainder : remainder + 2
    }
}

private struct AliasHomeRibbonMaterialLayer: View {
    let kind: AliasHomeRibbonShape.Kind
    let loopOffset: Double
    let deformation: AliasRibbonDeformation?

    var body: some View {
        Canvas { context, size in
            let geometry = AliasRibbonGeometry(
                kind: kind,
                rect: CGRect(origin: .zero, size: size),
                loopOffset: loopOffset,
                deformation: deformation
            )
            let seams = AliasRibbonLoopMaterial.seams(
                for: kind,
                loopOffset: loopOffset
            )
            let sampleCount = 120
            var divisions = (0...sampleCount).map {
                Double($0) / Double(sampleCount)
            }
            divisions.append(contentsOf: seams.map(\.progress))
            divisions.sort()

            for index in 0..<(divisions.count - 1) {
                let start = divisions[index]
                let end = divisions[index + 1]
                guard end - start > 0.000_01 else { continue }
                let midpoint = (start + end) / 2
                let coordinate = AliasRibbonLoopMaterial.coordinate(
                    for: kind,
                    progress: midpoint,
                    loopOffset: loopOffset
                )
                context.fill(
                    geometry.segmentPath(
                        from: max(start - 0.000_3, 0),
                        to: min(end + 0.000_3, 1)
                    ),
                    with: .color(AliasRibbonLoopMaterial.color(at: coordinate))
                )
            }

            for seam in seams {
                context.fill(
                    geometry.jointPath(
                        at: seam.progress,
                        materialIndex: seam.materialIndex
                    ),
                    with: .color(StudioTheme.paperInk.opacity(0.14))
                )
            }
        }
    }
}

private struct AliasHomeRibbonDeformedShape: Shape {
    let kind: AliasHomeRibbonShape.Kind
    let loopOffset: Double
    let deformation: AliasRibbonDeformation?

    func path(in rect: CGRect) -> Path {
        AliasRibbonGeometry(
            kind: kind,
            rect: rect,
            loopOffset: loopOffset,
            deformation: deformation
        ).outlinePath()
    }
}

private struct AliasRibbonGeometry {
    struct Interaction {
        let progress: Double
        let tangent: CGVector
    }

    private struct Sample {
        let progress: Double
        let edgeA: CGPoint
        let edgeB: CGPoint
    }

    private struct BaseGeometry {
        let samples: [Sample]
        let length: Double
    }

    private final class BaseGeometryBox: NSObject {
        let geometry: BaseGeometry

        init(_ geometry: BaseGeometry) {
            self.geometry = geometry
        }
    }

    private static let baseGeometryCache = NSCache<NSString, BaseGeometryBox>()

    let totalLength: Double
    private let baseGeometry: BaseGeometry
    private let kind: AliasHomeRibbonShape.Kind
    private let loopOffset: Double
    private let deformation: AliasRibbonDeformation?

    init(
        kind: AliasHomeRibbonShape.Kind,
        rect: CGRect,
        loopOffset: Double = 0,
        deformation: AliasRibbonDeformation? = nil
    ) {
        let baseGeometry = Self.baseGeometry(for: kind, in: rect)
        totalLength = baseGeometry.length
        self.baseGeometry = baseGeometry
        self.kind = kind
        self.loopOffset = loopOffset
        self.deformation = deformation
    }

    func interaction(at point: CGPoint) -> Interaction {
        var closestProgress = 0.0
        var closestTangent = CGVector(dx: 0, dy: 1)
        var closestDistanceSquared = Double.greatestFiniteMagnitude

        let samples = baseGeometry.samples
        for index in 0..<(samples.count - 1) {
            let start = Self.center(of: edges(at: samples[index].progress))
            let end = Self.center(of: edges(at: samples[index + 1].progress))
            let dx = Double(end.x - start.x)
            let dy = Double(end.y - start.y)
            let lengthSquared = max((dx * dx) + (dy * dy), 0.000_1)
            let pointX = Double(point.x - start.x)
            let pointY = Double(point.y - start.y)
            let segmentPosition = min(max(((pointX * dx) + (pointY * dy)) / lengthSquared, 0), 1)
            let projectedX = Double(start.x) + (dx * segmentPosition)
            let projectedY = Double(start.y) + (dy * segmentPosition)
            let distanceX = Double(point.x) - projectedX
            let distanceY = Double(point.y) - projectedY
            let distanceSquared = (distanceX * distanceX) + (distanceY * distanceY)

            if distanceSquared < closestDistanceSquared {
                let startProgress = samples[index].progress
                let endProgress = samples[index + 1].progress
                let length = sqrt(lengthSquared)
                closestDistanceSquared = distanceSquared
                closestProgress = startProgress
                    + ((endProgress - startProgress) * segmentPosition)
                closestTangent = CGVector(dx: dx / length, dy: dy / length)
            }
        }

        return Interaction(progress: closestProgress, tangent: closestTangent)
    }

    func segmentPath(from start: Double, to end: Double) -> Path {
        let startEdges = edges(at: start)
        let endEdges = edges(at: end)
        var path = Path()
        path.move(to: startEdges.edgeA)
        path.addLine(to: endEdges.edgeA)
        path.addLine(to: endEdges.edgeB)
        path.addLine(to: startEdges.edgeB)
        path.closeSubpath()
        return path
    }

    func jointPath(at progress: Double, materialIndex: Int) -> Path {
        let halfWidth = 2.2 / totalLength
        let irregularity = 0.9 / totalLength
        let direction = materialIndex.isMultiple(of: 2) ? 1.0 : -1.0
        let lowerA = edges(at: progress - halfWidth - (irregularity * direction)).edgeA
        let lowerB = edges(at: progress - halfWidth + (irregularity * direction)).edgeB
        let upperB = edges(at: progress + halfWidth - (irregularity * direction)).edgeB
        let upperA = edges(at: progress + halfWidth + (irregularity * direction)).edgeA
        var path = Path()
        path.move(to: lowerA)
        path.addLine(to: lowerB)
        path.addLine(to: upperB)
        path.addLine(to: upperA)
        path.closeSubpath()
        return path
    }

    func outlinePath() -> Path {
        let outlineSamples = 120
        var path = Path()
        path.move(to: edges(at: 0).edgeA)

        for index in 1...outlineSamples {
            path.addLine(to: edges(at: Double(index) / Double(outlineSamples)).edgeA)
        }
        for index in (0...outlineSamples).reversed() {
            path.addLine(to: edges(at: Double(index) / Double(outlineSamples)).edgeB)
        }

        path.closeSubpath()
        return path
    }

    private func edges(at progress: Double) -> (edgeA: CGPoint, edgeB: CGPoint) {
        let clampedProgress = min(max(progress, 0), 1)
        let samples = baseGeometry.samples
        var lowerBound = 0
        var upperBound = samples.count - 1
        while lowerBound < upperBound {
            let midpoint = (lowerBound + upperBound) / 2
            if samples[midpoint].progress < clampedProgress {
                lowerBound = midpoint + 1
            } else {
                upperBound = midpoint
            }
        }
        let upperIndex = lowerBound
        let lowerIndex = max(upperIndex - 1, 0)
        let lower = samples[lowerIndex]
        let upper = samples[upperIndex]
        let span = max(upper.progress - lower.progress, 0.000_1)
        let fraction = (clampedProgress - lower.progress) / span
        var edgeA = Self.interpolate(lower.edgeA, upper.edgeA, fraction: fraction)
        var edgeB = Self.interpolate(lower.edgeB, upper.edgeB, fraction: fraction)

        let center = Self.center(of: (edgeA: edgeA, edgeB: edgeB))
        let crossX = Double(edgeB.x - edgeA.x)
        let crossY = Double(edgeB.y - edgeA.y)
        let crossLength = max(hypot(crossX, crossY), 0.000_1)
        let normal = CGVector(dx: crossX / crossLength, dy: crossY / crossLength)
        let materialCoordinate = AliasRibbonLoopMaterial.coordinate(
            for: kind,
            progress: clampedProgress,
            loopOffset: loopOffset
        )
        let travelingProfile = Self.materialGeometryProfile(at: materialCoordinate)
        let anchoredWeight = sin(.pi * clampedProgress)
        let lateralOffset = travelingProfile.lateralOffset * anchoredWeight
        let shiftedCenter = CGPoint(
            x: center.x + CGFloat(normal.dx * lateralOffset),
            y: center.y + CGFloat(normal.dy * lateralOffset)
        )
        let halfWidthX = Double(edgeB.x - edgeA.x) * 0.5 * travelingProfile.widthScale
        let halfWidthY = Double(edgeB.y - edgeA.y) * 0.5 * travelingProfile.widthScale
        edgeA = CGPoint(
            x: shiftedCenter.x - CGFloat(halfWidthX),
            y: shiftedCenter.y - CGFloat(halfWidthY)
        )
        edgeB = CGPoint(
            x: shiftedCenter.x + CGFloat(halfWidthX),
            y: shiftedCenter.y + CGFloat(halfWidthY)
        )

        if let deformation {
            let distance = (clampedProgress - deformation.progress) / 0.13
            let localWeight = exp(-(distance * distance))
                * sin(.pi * clampedProgress)
            let offset = Double(deformation.amount) * localWeight
            edgeA.x += CGFloat(deformation.normal.dx * offset)
            edgeA.y += CGFloat(deformation.normal.dy * offset)
            edgeB.x += CGFloat(deformation.normal.dx * offset)
            edgeB.y += CGFloat(deformation.normal.dy * offset)
        }

        return (edgeA, edgeB)
    }

    private static func materialGeometryProfile(
        at coordinate: Double
    ) -> (lateralOffset: Double, widthScale: Double) {
        let normalizedCoordinate = coordinate
            .truncatingRemainder(dividingBy: 2)
        let positiveCoordinate = normalizedCoordinate >= 0
            ? normalizedCoordinate
            : normalizedCoordinate + 2
        let angle = positiveCoordinate * .pi
        // Keep the broad component quiet so material bends travel without
        // making the entire visible run appear to slide sideways.
        let lateralOffset = (0.8 * sin(angle + 0.35))
            + (3.6 * sin((2 * angle) - 0.8))
            + (1.2 * sin((4 * angle) + 1.4))
            + (0.6 * sin((6 * angle) - 0.2))
        let widthScale = 1
            + (0.055 * sin(angle - 1.1))
            + (0.025 * sin((3 * angle) + 0.4))
        return (lateralOffset, widthScale)
    }

    private static func baseGeometry(
        for kind: AliasHomeRibbonShape.Kind,
        in rect: CGRect
    ) -> BaseGeometry {
        let kindKey = kind == .leftRun ? "left" : "right"
        let cacheKey = NSString(
            string: "\(kindKey)|\(rect.minX)|\(rect.minY)|\(rect.width)|\(rect.height)"
        )

        if let cached = baseGeometryCache.object(forKey: cacheKey) {
            return cached.geometry
        }

        let geometry = makeBaseGeometry(for: kind, in: rect)
        baseGeometryCache.setObject(BaseGeometryBox(geometry), forKey: cacheKey)
        return geometry
    }

    private static func makeBaseGeometry(
        for kind: AliasHomeRibbonShape.Kind,
        in rect: CGRect
    ) -> BaseGeometry {
        let sampleCount = 120
        let rawSamples = (0...sampleCount).map { index in
            rawEdges(
                for: kind,
                in: rect,
                at: Double(index) / Double(sampleCount)
            )
        }
        var cumulativeLengths = [Double](repeating: 0, count: rawSamples.count)

        for index in 1..<rawSamples.count {
            let previous = center(of: rawSamples[index - 1])
            let current = center(of: rawSamples[index])
            cumulativeLengths[index] = cumulativeLengths[index - 1]
                + hypot(Double(current.x - previous.x), Double(current.y - previous.y))
        }

        let measuredLength = max(cumulativeLengths.last ?? 0, 1)
        let samples = rawSamples.enumerated().map { index, edges in
            Sample(
                progress: cumulativeLengths[index] / measuredLength,
                edgeA: edges.edgeA,
                edgeB: edges.edgeB
            )
        }
        return BaseGeometry(samples: samples, length: measuredLength)
    }

    private static func rawEdges(
        for kind: AliasHomeRibbonShape.Kind,
        in rect: CGRect,
        at parameter: Double
    ) -> (edgeA: CGPoint, edgeB: CGPoint) {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(
                x: rect.minX + x / 900 * rect.width,
                y: rect.minY + y / 1_750 * rect.height
            )
        }

        switch kind {
        case .leftRun:
            return (
                cubic(
                    point(205, -55),
                    point(-75, 240),
                    point(-95, 1_100),
                    point(55, 1_800),
                    parameter
                ),
                cubic(
                    point(245, -20),
                    point(-35, 260),
                    point(-70, 1_100),
                    point(120, 1_800),
                    parameter
                )
            )
        case .rightRun:
            return (
                cubic(
                    point(950, 158),
                    point(760, 405),
                    point(625, 920),
                    point(497, 1_800),
                    parameter
                ),
                cubic(
                    point(982, 194),
                    point(823, 452),
                    point(720, 920),
                    point(538, 1_800),
                    parameter
                )
            )
        }
    }

    private static func cubic(
        _ start: CGPoint,
        _ control1: CGPoint,
        _ control2: CGPoint,
        _ end: CGPoint,
        _ parameter: Double
    ) -> CGPoint {
        let inverse = 1 - parameter
        let startWeight = inverse * inverse * inverse
        let control1Weight = 3 * inverse * inverse * parameter
        let control2Weight = 3 * inverse * parameter * parameter
        let endWeight = parameter * parameter * parameter
        return CGPoint(
            x: (Double(start.x) * startWeight)
                + (Double(control1.x) * control1Weight)
                + (Double(control2.x) * control2Weight)
                + (Double(end.x) * endWeight),
            y: (Double(start.y) * startWeight)
                + (Double(control1.y) * control1Weight)
                + (Double(control2.y) * control2Weight)
                + (Double(end.y) * endWeight)
        )
    }

    private static func center(
        of edges: (edgeA: CGPoint, edgeB: CGPoint)
    ) -> CGPoint {
        CGPoint(
            x: (edges.edgeA.x + edges.edgeB.x) / 2,
            y: (edges.edgeA.y + edges.edgeB.y) / 2
        )
    }

    private static func interpolate(
        _ start: CGPoint,
        _ end: CGPoint,
        fraction: Double
    ) -> CGPoint {
        CGPoint(
            x: Double(start.x) + (Double(end.x - start.x) * fraction),
            y: Double(start.y) + (Double(end.y - start.y) * fraction)
        )
    }
}

private struct AliasHomeRibbonShape: Shape {
    enum Kind {
        case leftRun
        case rightRun
    }

    let kind: Kind
    let loopOffset: Double
    let deformation: AliasRibbonDeformation?

    func path(in rect: CGRect) -> Path {
        AliasRibbonGeometry(
            kind: kind,
            rect: rect,
            loopOffset: loopOffset,
            deformation: deformation
        ).outlinePath()
    }
}

private struct AliasHomeRibbonHitShape: Shape {
    let kind: AliasHomeRibbonShape.Kind
    let loopOffset: Double
    let deformation: AliasRibbonDeformation?

    func path(in rect: CGRect) -> Path {
        let visiblePath = AliasHomeRibbonShape(
            kind: kind,
            loopOffset: loopOffset,
            deformation: deformation
        ).path(in: rect)
        var hitPath = visiblePath
        hitPath.addPath(
            visiblePath.strokedPath(
                StrokeStyle(lineWidth: 24, lineCap: .round, lineJoin: .round)
            )
        )
        return hitPath
    }
}
