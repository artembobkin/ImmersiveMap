// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import SwiftUI

/// The map when its style file gave settings, and why it cannot draw when
/// it gave none. The choice is made inside this view, so the type of
/// `ImmersiveMapView.body` stays one and the host view keeps its identity.
struct StyleFileGate<Map: View>: View {
    let settings: ImmersiveMapSettings?
    let error: ImmersiveMapStyleFileError?
    @ViewBuilder let map: (ImmersiveMapSettings) -> Map

    var body: some View {
        if let settings {
            map(settings)
        } else {
            StyleFileUnavailableView(error: error)
        }
    }
}

/// What `ImmersiveMapView` shows in place of the map when its style file
/// gave no settings (a file the engine ships whose resource could not be
/// read): one centred paragraph that says the map cannot draw and why, as
/// `RendererUnavailableView` says it for a renderer that cannot be built.
/// A map has no settings but a file's, so without them nothing is drawn.
struct StyleFileUnavailableView: View {
    let error: ImmersiveMapStyleFileError?

    /// The space between the text and the view's edges, in points.
    private static let margin: CGFloat = 24

    var body: some View {
        Text("The map cannot draw.\n\(error?.description ?? "It has no style file.")")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(Self.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
    }
}
