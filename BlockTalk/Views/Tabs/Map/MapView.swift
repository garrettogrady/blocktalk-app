import MapKit
import SwiftUI

/// Identifiable wrapper so the pin-detail sheet is item-driven (presents only
/// once the post is resolved, never blank).
struct PinDetailItem: Identifiable {
    let pin: Pin
    let post: Post
    var id: UUID { pin.id }
}

struct MapTabView: View {
    @Environment(AppState.self) private var appState
    @Environment(LocationService.self) private var locationService
    @Environment(LocalContentStore.self) private var localContent
    @Environment(ContentEditStore.self) private var edits
    @Environment(NeighborhoodCache.self) private var neighborhoodCache
    @State private var viewModel = MapViewModel()
    @State private var showComposeForPin = false
    /// The one-time "every pin is a post" explainer.
    @AppStorage("hasSeenMapPinsTip") private var hasSeenMapPinsTip = false
    // Unified drop mode: the place being composed to (a tagged business, if the
    // user searched one) plus the in-drop search bar's own state.
    @State private var composePlace: TaggedPlace?
    @State private var dropSearchQuery = ""
    @State private var dropSearchResults: [TaggedPlace] = []
    @State private var dropSearchLoading = false
    @State private var dropTaggedPlace: TaggedPlace?
    @FocusState private var dropSearchFocused: Bool
    @State private var polygons: [NeighborhoodPolygon] = []
    /// The neighborhood the user tapped — highlighted + named in a bottom card,
    /// pending confirmation. Tap-to-select-then-confirm (not instant navigate).
    @State private var selectedNeighborhood: String?
    // Item-driven so the sheet only presents once the post is resolved — avoids
    // the blank-first-tap sheet that `.sheet(isPresented:)` + separate state hits.
    @State private var selectedPinDetail: PinDetailItem?
    /// A business with several posts: tapping its marker lists them all.
    @State private var selectedPlace: PlaceGroup?
    /// The pin the person arrived for (from a post's map, pin chip or "View on
    /// map"). Drawn larger with its name while every other pin fades back, so it
    /// can't be lost among its neighbors. Stays through panning and zooming;
    /// cleared by tapping another pin, tapping empty map, or leaving the tab.
    @State private var highlightedPin: Pin?
    /// The post to list first when a highlighted business marker is opened.
    @State private var placeFeaturedPinId: UUID?
    /// "Say something about X" was tapped in that list; compose opens once the
    /// list has finished dismissing (two presentations can't overlap).
    @State private var pendingPlaceCompose: TaggedPlace?
    @State private var pinLoadFailed = false
    @State private var mapCenter = CLLocationCoordinate2D(latitude: 40.7193, longitude: -73.9911)
    // The geographic coordinate directly under the drop reticle. Range-checking
    // and pin placement both use THIS (not region.center) so what you aim is
    // exactly what's checked and where the pin lands.
    /// The coordinate the pin will drop at: whatever the map says is under the
    /// reticle's screen point. Re-read after every camera change.
    @State private var reticleCoord: CLLocationCoordinate2D?
    /// Where the reticle is drawn, in the MapReader's `.local` space. The
    /// reticle is a fixed screen overlay (so it glides with the map while you
    /// pan, no lag), and this point is set from the GPS fix itself: once the
    /// camera has flown to the user, MapKit is asked where that coordinate
    /// landed on screen and the reticle is drawn exactly there. No guessing
    /// about margins or camera bias.
    @State private var reticlePoint: CGPoint?
    @State private var mapSize: CGSize = .zero
    /// The coordinate the reticle should be placed on once the next camera move
    /// settles (entering drop mode, picking a business).
    @State private var pendingReticleTarget: CLLocationCoordinate2D?
    /// The exact spot confirmed with "Drop pin here", captured BEFORE leaving
    /// drop mode (which clears the reticle) so compose always gets it.
    @State private var confirmedDropCoordinate: CLLocationCoordinate2D?
    /// Drop mode was opened from compose's "Drop a pin": the person has already
    /// written something, so the button returns them to it ("Use this spot").
    @State private var dropFromCompose = false
    /// Carried into compose so it can say "STEP 2 OF 2" for the map-first flow.
    @State private var composeFromMapFlow = false
    @State private var reticleZoomToggle = false
    /// The polygon the user is physically standing in, captured when drop mode starts.
    /// The pin must land inside THIS polygon — a true geometric fence that doesn't
    /// depend on neighborhood-name matching (which diverges for Flatiron / Yorkville /
    /// South Bronx and would otherwise silently disable the fence).
    @State private var fencePolygon: NeighborhoodPolygon?
    @State private var cameraPosition: MapCameraPosition = .region(
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 40.7193, longitude: -73.9911),
            span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.024)
        )
    )
    @State private var showPreFrame = false
    /// Whether we've already recentered the map on the user's location this session.
    @State private var didCenterOnUser = false

    // Known LES corners for the 200m drop-mode snap
    private let knownCorners: [(name: String, coord: CLLocationCoordinate2D)] = [
        ("Stanton & Norfolk", CLLocationCoordinate2D(latitude: 40.7211, longitude: -73.9871)),
        ("Essex & Rivington", CLLocationCoordinate2D(latitude: 40.7196, longitude: -73.9878)),
        ("Houston & Ludlow", CLLocationCoordinate2D(latitude: 40.7222, longitude: -73.9877)),
        ("Delancey & Allen", CLLocationCoordinate2D(latitude: 40.7186, longitude: -73.9898)),
        ("Clinton & Delancey", CLLocationCoordinate2D(latitude: 40.7181, longitude: -73.9862)),
    ]

    var body: some View {
        ZStack {
            MapReader { proxy in
            Map(position: $cameraPosition, interactionModes: .all) {
                // Neighborhood polygon overlays
                ForEach(polygons) { polygon in
                    let isCurrent = isCurrentNeighborhood(polygon.name)
                    let isSelected = selectedNeighborhood == polygon.name
                    ForEach(Array(polygon.rings.enumerated()), id: \.offset) { _, ring in
                        MapPolygon(coordinates: ring)
                            .stroke(
                                isSelected || isCurrent ? Color.btLime : Color.white.opacity(0.58),
                                lineWidth: isSelected ? 2.5 : (isCurrent ? 1.5 : 1.7)
                            )
                            .foregroundStyle(
                                isSelected
                                    ? Color.btLime.opacity(0.22)
                                    : isCurrent
                                        ? Color.btLime.opacity(0.07)
                                        : Color.white.opacity(0.02)
                            )
                    }
                }

                // Neighborhood names come from the base map only — we no longer
                // draw our own lime label over the highlighted one (it showed
                // inconsistently vs the base-map labels). The highlighted polygon
                // is still marked by its lime outline/fill, and the bottom card
                // names the tapped neighborhood.

                // Pin annotations (bundled samples + anything created this session)
                ForEach(singlePins.filter { $0.id != highlightedPin?.id }) { pin in
                    Annotation("", coordinate: pin.coordinate) {
                        // Route 2: business-tagged pins are house-blue with their
                        // category glyph; plain corners stay lime dots.
                        PulsatingPinView(
                            tint: pin.placeName != nil ? Color.btHouse : Color.btLime,
                            symbol: pin.placeName != nil ? (pin.placeSymbol ?? "mappin.circle.fill") : nil,
                            // While dropping, freeze their pulse and dim them so the pin
                            // you're placing is the only thing that stands out.
                            intensity: viewModel.isDropMode ? 0 : pinIntensity(for: pin)
                        )
                        .opacity(otherPinOpacity)
                        .onTapGesture {
                            highlightedPin = nil
                            openPinDetail(pin)
                        }
                    }
                }

                // A business with 2+ posts: ONE marker with a count (the pins sit
                // on the same coordinate, so separate dots would hide each other).
                ForEach(groupedPlaces.filter { !isHighlighted($0) }) { group in
                    Annotation(group.name, coordinate: group.coordinate) {
                        PlaceGroupMarker(symbol: group.symbol, count: group.pins.count)
                            .opacity(otherPinOpacity)
                            .onTapGesture {
                                highlightedPin = nil
                                placeFeaturedPinId = nil
                                selectedPlace = group
                            }
                    }
                }

                // The pin the person came for, declared after the others so it
                // draws over them: a lone pin, or the counted marker of the
                // business it belongs to.
                if let pin = highlightedPin, !viewModel.isDropMode {
                    if let group = groupedPlaces.first(where: isHighlighted) {
                        Annotation("", coordinate: group.coordinate) {
                            HighlightedPinMarker(tint: .btHouse, symbol: group.symbol,
                                                 count: group.pins.count, label: group.name)
                                .onTapGesture {
                                    // The list opens with the post they came from first.
                                    placeFeaturedPinId = pin.id
                                    selectedPlace = group
                                }
                        }
                    } else if singlePins.contains(where: { $0.id == pin.id }) {
                        Annotation("", coordinate: pin.coordinate) {
                            HighlightedPinMarker(
                                tint: pin.placeName != nil ? .btHouse : .btLime,
                                symbol: pin.placeName != nil ? (pin.placeSymbol ?? "mappin.circle.fill") : nil,
                                label: pin.placeName ?? pin.cornerName)
                                .onTapGesture { openPinDetail(pin) }
                        }
                    }
                }

                // House-blue "you are here" dot — only once location is granted
                if let loc = locationService.currentLocation {
                    Annotation("", coordinate: loc) {
                        HouseBlueDot()
                    }
                }

                // Drop mode with a tagged business — a fixed pin locked on the place
                // (no movable reticle). The pin lands exactly here, not where you pan.
                if viewModel.isDropMode, let tagged = dropTaggedPlace {
                    Annotation("", coordinate: tagged.coordinate) {
                        PulsatingPinView(tint: .btHouse, symbol: tagged.symbol)
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .colorScheme(.dark)
            // Lift Apple's required logo/Legal up so the tab bar + bottom bars
            // don't clip it (App Store compliance).
            .mapControls { }
            .contentMargins(.bottom, 96, for: .automatic)
            // Settled-camera events only: a per-frame state write here re-rendered
            // every annotation during a drag, which made the pins jitter. The
            // reticle is a fixed screen overlay, so it glides with the map anyway;
            // the drop coordinate and in-range check refresh when the finger lifts,
            // which is before "Drop pin here" can be tapped.
            .onMapCameraChange { context in
                guard viewModel.isDropMode else { return }
                viewModel.updateRadius(from: context.region)
                mapCenter = context.region.center
                // A fly-to we started has settled: draw the reticle wherever the
                // target coordinate landed on screen, and we're done placing.
                if let target = pendingReticleTarget {
                    pendingReticleTarget = nil
                    placeReticlePoint(for: target, proxy: proxy)
                    return
                }
                // Placement never got a camera event (cleared by the safety timer):
                // any later event heals it from the coordinate we still have.
                if reticlePoint == nil, let c = reticleCoord {
                    placeReticlePoint(for: c, proxy: proxy)
                    return
                }
                // The drop coordinate is whatever is under the reticle now.
                if let pt = reticlePoint {
                    reticleCoord = proxy.convert(pt, from: .local)
                }
            }
            // Leaving drop mode (Cancel, Drop pin here, View on map) clears the
            // reticle so the next entry starts clean instead of from stale state.
            .onChange(of: viewModel.isDropMode) { _, dropping in
                if dropping {
                    highlightedPin = nil
                    // No-GPS entry draws the reticle at a default screen point;
                    // give it a coordinate now rather than waiting for a pan.
                    if pendingReticleTarget == nil, reticleCoord == nil, let pt = reticlePoint {
                        reticleCoord = proxy.convert(pt, from: .local)
                    }
                } else {
                    resetReticle()
                }
            }
            // Tap to select; tap the selected one again to open its feed; tap
            // empty water/far away to deselect. Skips taps on a pin.
            .onTapGesture { screenPoint in
                guard !viewModel.isDropMode,
                      let coord = proxy.convert(screenPoint, from: .local),
                      !isNearPin(coord) else { return }
                // With a pin marked, the first tap on empty map only puts the
                // map back to normal; it doesn't also select a neighborhood.
                if highlightedPin != nil {
                    highlightedPin = nil
                    return
                }
                handleTap(at: coord)
            }
            }
            // Reticle: a screen overlay in the MapReader's `.local` space, so it
            // glides with the map while panning. Its foot (bottom edge) sits on
            // reticlePoint, the point the drop coordinate is read from.
            .overlay {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { mapSize = geo.size }
                        .onChange(of: geo.size) { _, newValue in mapSize = newValue }
                    if viewModel.isDropMode, dropTaggedPlace == nil, let pt = reticlePoint {
                        // .position places the view's CENTER; shift up half the
                        // height so the foot of the stem lands on pt.
                        PinDropOverlay()
                            .fixedSize()
                            .position(x: pt.x, y: pt.y - PinDropOverlay.height / 2)
                    }
                }
            }
            .ignoresSafeArea() // on the MapReader so its `.local` space == tap space
            // MapReader

            // Tap-outside catcher: while the drop search is focused, a tap on the
            // map (anywhere but the search field/results) drops the keyboard + list.
            if viewModel.isDropMode && dropSearchFocused {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { dismissDropSearch() }
            }

            // Top pills
            VStack {
                if viewModel.isDropMode {
                    VStack(spacing: BTSpacing.sm) {
                        dropSearchBar
                        // The results list replaces the status pill while searching;
                        // the pill returns (with the tag, if one was picked) when idle.
                        if dropSearchFocused {
                            dropSearchResultsCard
                        } else {
                            dropModePill
                        }
                    }
                    .padding(.horizontal, BTSpacing.lg)
                    .padding(.top, BTSpacing.sm)
                } else {
                    VStack(spacing: BTSpacing.sm) {
                        // Top pill — "You're in X" only makes sense once we
                        // actually know where you are (location granted). Off →
                        // a logical "location off" note instead of a false home.
                        HStack(spacing: BTSpacing.xs) {
                            if locationService.permissionState == .granted {
                                if appState.physicalNeighborhood != nil || locationService.currentNeighborhood != nil {
                                    Circle().fill(Color.btLime).frame(width: 6, height: 6)
                                    Text("You're in \(hereShortCode)")
                                        .font(BTFont.bodySemibold(size: 12))
                                        .foregroundStyle(Color.btText)
                                } else if outsideCoverage {
                                    // The fix landed outside every covered
                                    // neighborhood: say so instead of spinning forever
                                    // (the Feed tab already does).
                                    Circle().fill(Color.btWarn).frame(width: 6, height: 6)
                                    Text("Outside BlockTalk · viewing only")
                                        .font(BTFont.bodySemibold(size: 12))
                                        .foregroundStyle(Color.btText)
                                } else {
                                    // Granted but not resolved yet — don't assert a
                                    // false "You're in NYC" while the FAB below says
                                    // "Finding your neighborhood…".
                                    ProgressView().tint(Color.btText2).scaleEffect(0.7)
                                    Text("Locating…")
                                        .font(BTFont.bodySemibold(size: 12))
                                        .foregroundStyle(Color.btText2)
                                }
                            } else {
                                Image(systemName: "location.slash.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color.btWarn)
                                Text("Location off · viewing only")
                                    .font(BTFont.bodySemibold(size: 12))
                                    .foregroundStyle(Color.btText)
                            }
                        }
                        .padding(.horizontal, BTSpacing.md)
                        .padding(.vertical, BTSpacing.sm)
                        .background(Color.btSurface.opacity(0.95))
                        .clipShape(Capsule())

                        // Contextual hint — only while nothing's selected. The
                        // moment you tap a neighborhood, the bottom card takes over
                        // and this gets out of the way.
                        if selectedNeighborhood == nil {
                            Text("Tap a neighborhood to view its feed")
                                .font(BTFont.body(size: 11))
                                .foregroundStyle(Color.btText2)
                                .padding(.horizontal, BTSpacing.md)
                                .padding(.vertical, BTSpacing.xs)
                                .background(Color.btSurface.opacity(0.9))
                                .clipShape(Capsule())
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        // Pins failed to load: say so, with a way to try again,
                        // so it does not pass for an empty map.
                        if viewModel.pinsLoadFailed {
                            Button {
                                Task { await viewModel.loadAllPins() }
                            } label: {
                                Text("Couldn't load pins. Tap to retry.")
                                    .font(BTFont.bodySemibold(size: 12.5))
                                    .foregroundStyle(Color.btWarn)
                                    .padding(.horizontal, BTSpacing.lg)
                                    .frame(minHeight: 44)
                                    .background(Color.btSurface.opacity(0.96))
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(Color.btWarn.opacity(0.5), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }

                        // One-time explainer for what the pins are.
                        if !hasSeenMapPinsTip {
                            mapPinsTip
                                .padding(.horizontal, BTSpacing.lg)
                                .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, BTSpacing.sm)
                }

                Spacer()
            }

            // Drop mode overlay (the reticle itself is drawn inside the MapReader
            // so it shares the map's coordinate space — see .overlay above).
            if viewModel.isDropMode {
                VStack {
                    Spacer()
                    HStack(spacing: BTSpacing.md) {
                        Button {
                            viewModel.cancelDrop()
                            resetDropSearch()
                            dropFromCompose = false
                        } label: {
                            Text("Cancel")
                                .font(BTFont.bodySemibold(size: 15))
                                .foregroundStyle(Color.btText)
                                .frame(width: 96)
                                .padding(.vertical, BTSpacing.md)
                                .background(Color.btSurface)
                                .cornerRadius(BTRadius.md)
                                .overlay(
                                    RoundedRectangle(cornerRadius: BTRadius.md)
                                        .stroke(Color.btLine, lineWidth: 1)
                                )
                        }

                        Button {
                            // Capture the drop location (mapCenter = the reticle),
                            // then leave drop mode so we don't return to it after
                            // posting — that stranded the user in the drop overlay.
                            guard dropInRange, reticleReady else { return }
                            confirmedDropCoordinate = effectiveDropCoordinate
                            composePlace = dropTaggedPlace   // nil → plain pin
                            composeFromMapFlow = !dropFromCompose
                            dropFromCompose = false
                            showComposeForPin = true
                            viewModel.cancelDrop()
                            resetDropSearch()
                        } label: {
                            Text(dropButtonTitle)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .font(BTFont.bodySemibold(size: 15))
                                .foregroundStyle(dropInRange && reticleReady ? Color.btBg : Color.btText3)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, BTSpacing.md)
                                .background(dropInRange && reticleReady ? Color.btLime : Color.btSurface2)
                                .cornerRadius(BTRadius.md)
                        }
                        .disabled(!dropInRange || !reticleReady)
                    }
                    .padding(.horizontal, BTSpacing.lg)
                    .padding(.bottom, BTSpacing.xxxl)
                }
            }

            // Locate button: the way back after panning away. Hidden while
            // picking a spot (the crosshair owns the map then) and while the
            // neighborhood card is up (it spans the width).
            if !viewModel.isDropMode, selectedNeighborhood == nil,
               locationService.currentLocation != nil {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button { recenterOnUser() } label: {
                            Image(systemName: "location.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.btHouse)
                                .frame(width: 44, height: 44)
                                .background(Color.btSurface.opacity(0.96))
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color.btLine, lineWidth: 1))
                                .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Go to my location")
                    }
                    .padding(.trailing, BTSpacing.lg)
                    .padding(.bottom, BTSpacing.xxxl)
                }
            }

            // Selection card, FAB, or location gate
            if !viewModel.isDropMode {
                VStack {
                    Spacer()

                    if let selected = selectedNeighborhood {
                        selectionCard(selected)
                            .padding(.horizontal, BTSpacing.lg)
                            .padding(.bottom, BTSpacing.xxxl)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if locationService.permissionState == .granted {
                        if appState.physicalNeighborhood != nil || locationService.currentNeighborhood != nil {
                            Button {
                                // Into unified drop mode: crosshair on the map + a
                                // search bar up top (search a business OR pick a spot).
                                enterCrosshairDrop()
                            } label: {
                                HStack(spacing: BTSpacing.sm) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 15, weight: .bold))
                                    Text("Post on the map")
                                        .font(BTFont.bodySemibold(size: 14))
                                }
                                .foregroundStyle(Color.btOnAccent)
                                .padding(.horizontal, BTSpacing.xl)
                                .padding(.vertical, BTSpacing.md)
                                .background(Color.btLime)
                                .clipShape(Capsule())
                                .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                            }
                            .padding(.bottom, BTSpacing.xxxl)
                        } else if outsideCoverage {
                            // Same wording as the Feed tab's outside-coverage bar.
                            Text("You're outside a BlockTalk neighborhood. Browse anywhere; post from inside one.")
                                .font(BTFont.bodySemibold(size: 12))
                                .foregroundStyle(Color.btText2)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, BTSpacing.xl)
                                .padding(.vertical, BTSpacing.md)
                                .background(Color.btSurface2)
                                .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
                                .overlay(RoundedRectangle(cornerRadius: BTRadius.lg).stroke(Color.btLine, lineWidth: 1))
                                .padding(.horizontal, BTSpacing.xl)
                                .padding(.bottom, BTSpacing.xxxl)
                        } else {
                            // GPS granted but not resolved yet — don't offer a drop
                            // that would geofence against the LES fallback.
                            HStack(spacing: BTSpacing.sm) {
                                ProgressView().tint(Color.btText2).scaleEffect(0.8)
                                Text("Finding your neighborhood…")
                                    .font(BTFont.bodySemibold(size: 14))
                            }
                            .foregroundStyle(Color.btText2)
                            .padding(.horizontal, BTSpacing.xl)
                            .padding(.vertical, BTSpacing.md)
                            .background(Color.btSurface2)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.btLine, lineWidth: 1))
                            .padding(.bottom, BTSpacing.xxxl)
                        }
                    } else {
                        // Location gate — same centered-capsule shape + position as
                        // the "Drop a thought" FAB above, so the two map states are
                        // consistent instead of a floating full-width pill.
                        Button {
                            locationGateTap(locationService, showPreFrame: $showPreFrame)
                        } label: {
                            HStack(spacing: BTSpacing.sm) {
                                Image(systemName: "location.slash.fill")
                                    .font(.system(size: 15, weight: .bold))
                                Text(locationService.permissionState == .denied
                                     ? "Open Settings · location off"
                                     : "Enable location to post")
                                    .font(BTFont.bodySemibold(size: 14))
                            }
                            .foregroundStyle(Color.btOnAccent)
                            .padding(.horizontal, BTSpacing.xl)
                            .padding(.vertical, BTSpacing.md)
                            .background(Color.btWarn)
                            .clipShape(Capsule())
                            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                        }
                        .padding(.bottom, BTSpacing.xxxl)
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showComposeForPin, onDismiss: {
            composePlace = nil
            confirmedDropCoordinate = nil
        }) {
            // Never read the live reticle here: it is cleared on leaving drop
            // mode, so the fallback would be the (biased) map center.
            let dropAt = confirmedDropCoordinate ?? dropCoordinate
            if let place = composePlace {
                // Search-first: open compose already pinned to + tagged with the place.
                ComposeView(
                    postingNeighborhood: appState.physicalNeighborhood ?? locationService.currentNeighborhood,
                    pinDropLocation: place.coordinate,
                    pinCornerName: snappedCorner(place.coordinate),
                    initialPlace: place,
                    stepLabel: composeFromMapFlow ? "STEP 2 OF 2" : nil
                )
            } else {
                // Crosshair drop: pin the exact reticle spot.
                ComposeView(
                    postingNeighborhood: appState.physicalNeighborhood ?? locationService.currentNeighborhood,
                    pinDropLocation: dropAt,
                    pinCornerName: snappedCorner(dropAt),
                    stepLabel: composeFromMapFlow ? "STEP 2 OF 2" : nil
                )
            }
        }
        .sheet(isPresented: $showPreFrame) {
            LocationPreFrameSheet()
        }
        .alert("Couldn't open this pin", isPresented: $pinLoadFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("We couldn't load this street comment. Check your connection and try again.")
        }
        .sheet(item: $selectedPinDetail) { detail in
            NavigationStack {
                // Pin detail draws the corner map + business (house-blue) / corner
                // (lime) color straight from the pin — the corner context a plain
                // PostDetailView drops. PinDetailView owns its title + share.
                PinDetailView(pin: detail.pin, post: detail.post,
                              onShowOnMap: { selectedPinDetail = nil })
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button {
                                selectedPinDetail = nil
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color.btText2)
                            }
                        }
                    }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $selectedPlace, onDismiss: {
            // Open compose only after the list is fully gone.
            if let place = pendingPlaceCompose {
                pendingPlaceCompose = nil
                composePlace = place
                showComposeForPin = true
            }
        }) { group in
            NavigationStack {
                PlacePostsView(group: group, onAddPost: canPost(at: group) ? {
                    pendingPlaceCompose = TaggedPlace(
                        name: group.name, category: group.category, symbol: group.symbol,
                        latitude: group.coordinate.latitude, longitude: group.coordinate.longitude)
                    selectedPlace = nil
                } : nil,
                featuredPinId: placeFeaturedPinId,
                onShowOnMap: { selectedPlace = nil })
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        // Coming back to the Map tab picks up pins dropped since it was built.
        .onChange(of: appState.selectedTab) { _, tab in
            if tab == 1 {
                Task { await viewModel.loadAllPins() }
            } else {
                // Leaving the map ends the "this is the one you came for" marking.
                highlightedPin = nil
            }
        }
        // Fires when the flag flips while the Map tab is already alive.
        .onChange(of: appState.pendingPinPlacement) { _, pending in
            if pending { enterDropFromCompose() }
        }
        // A post's map, pin chip or "View on map": center on the pin and mark it.
        // Observe the pin's id (UUID is Equatable; Pin is not) — onChange requires it.
        .onChange(of: appState.focusPin?.id) { _, _ in
            if let pin = appState.focusPin { goToPin(pin) }
        }
        // When location first becomes available (user just turned it on / first fix),
        // recenter the map on where they actually are — once.
        .onChange(of: locationService.currentLocation?.latitude) { _, _ in
            centerOnUserIfNeeded()
        }
        // In-drop search bar: debounce typing; load nearby the moment it's focused.
        .task(id: dropSearchQuery) {
            guard viewModel.isDropMode else { return }
            if !dropSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            }
            await runDropSearch()
        }
        .onChange(of: dropSearchFocused) { _, focused in
            if focused && dropSearchResults.isEmpty {
                Task { await runDropSearch() }
            }
        }
        .task {
            polygons = NeighborhoodPolygonLoader.load()
            #if DEBUG
            // Simulator demo: open straight into picking a spot.
            if FeedDemo.isOn, ProcessInfo.processInfo.arguments.contains("-feedDemoDrop") {
                try? await Task.sleep(for: .seconds(1.5))
                enterCrosshairDrop()
            }
            #endif
            // Also handle the case where the Map tab is being created for the
            // first time by this very hand-off — onChange never saw the flip,
            // so honor the pending request as soon as the polygons are ready.
            if appState.pendingPinPlacement { enterDropFromCompose() }
            if let pin = appState.focusPin { goToPin(pin) }
            centerOnUserIfNeeded()
            await viewModel.loadNeighborhoods()
            await viewModel.loadAllPins()
            #if DEBUG
            // Simulator demo: arrive as if from a post's map, with one pin marked.
            // Add -feedDemoMapFocusPlace for a business, or -feedDemoMapFocusGroup
            // for a business with several posts. Falls back to a sample corner.
            if FeedDemo.isOn, ProcessInfo.processInfo.arguments.contains("-feedDemoMapFocus") {
                let args = ProcessInfo.processInfo.arguments
                var pin: Pin?
                if args.contains("-feedDemoMapFocusGroup") {
                    pin = groupedPlaces.first?.pins.last
                } else if args.contains("-feedDemoMapFocusPlace") {
                    pin = singlePins.first { $0.placeName != nil }
                } else {
                    pin = singlePins.first { $0.placeName == nil && $0.cornerName != nil }
                }
                goToPin(pin ?? Pin(id: UUID(), userId: FeedDemo.user.id,
                                   latitude: 40.7186, longitude: -73.9898,
                                   cornerName: "Delancey & Allen", neighborhoodId: FeedDemo.home.id))
            }
            #endif
        }
    }

    /// "View on map" hand-off: fly to the pin at street zoom and open its detail.
    /// On the first location fix (or when the user turns location on), recenter the
    /// map on where they actually are — once — instead of the default LES landing.
    /// Skips while dropping a pin, with a neighborhood selected, during a "view on
    /// map" jump, or after the first center, so it never fights the user.
    private func centerOnUserIfNeeded() {
        guard !didCenterOnUser,
              locationService.permissionState == .granted,
              !viewModel.isDropMode,
              selectedNeighborhood == nil,
              appState.focusPin == nil,
              let here = locationService.currentLocation else { return }
        didCenterOnUser = true
        let region = MKCoordinateRegion(
            center: here,
            span: MKCoordinateSpan(latitudeDelta: 0.022, longitudeDelta: 0.018))
        withAnimation(.easeInOut(duration: 0.5)) { cameraPosition = .region(region) }
    }

    /// The locate button: fly back to where the person is standing.
    private func recenterOnUser() {
        guard let here = locationService.currentLocation else { return }
        selectedNeighborhood = nil
        didCenterOnUser = true
        let region = MKCoordinateRegion(
            center: here,
            span: MKCoordinateSpan(latitudeDelta: 0.022, longitudeDelta: 0.018))
        withAnimation(.easeInOut(duration: 0.5)) { cameraPosition = .region(region) }
    }

    private func goToPin(_ pin: Pin) {
        selectedNeighborhood = nil
        viewModel.cancelDrop()
        // The one-time recenter on the user must not override a deliberate jump.
        didCenterOnUser = true
        let region = MKCoordinateRegion(
            center: pin.coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.003))
        withAnimation(.easeInOut(duration: 0.45)) { cameraPosition = .region(region) }
        // Fly to the pin and leave the user ON the map — don't auto-open the
        // detail sheet, which would cover the map they came to see. The pin is
        // marked (larger, named, the rest faded) so it's the obvious one to tap.
        highlightedPin = pin
        appState.focusPin = nil
    }

    /// Enter drop mode in response to the compose → "drop a pin" hand-off.
    private func enterDropFromCompose() {
        enterCrosshairDrop()
        dropFromCompose = true
        appState.pendingPinPlacement = false
    }

    /// Start the crosshair reticle on your current location — the most useful
    /// starting point, and it keeps the pin in-range even if you'd panned away.
    private func enterCrosshairDrop() {
        resetDropSearch()
        selectedNeighborhood = nil
        if let here = locationService.currentLocation {
            // Capture the polygon the user is physically inside — the pin must land
            // in this same polygon. Computed once here (not per camera frame) to keep
            // the drag smooth. Nil if GPS is unresolved or the fix isn't inside any
            // bundled polygon → inRange falls back to name matching.
            // Standing just outside a line (GPS wobble on a corner) still fences
            // you to the nearest neighborhood rather than leaving you unfenced.
            fencePolygon = polygons.first { $0.contains(here) }
                ?? polygons.filter { $0.containsWithGrace(here) }
                    .map { ($0, $0.distanceToEdge(here)) }
                    .min { $0.1 < $1.1 }?.0
            placeReticle(at: here)
        } else {
            fencePolygon = nil
            // No fix: put the reticle a little above the visual center.
            reticleCoord = nil
            reticlePoint = CGPoint(x: mapSize.width / 2, y: mapSize.height * 0.42)
            focus(on: activeNeighborhoodName)
        }
        viewModel.enterDropMode()
    }

    /// Where the in-drop business search is centered: the reticle (where the pin is
    /// hovering) so a business at that exact corner surfaces even if you don't know its
    /// name; then live GPS; then the active neighborhood's centroid (for the sim).
    private var placeSearchCenter: CLLocationCoordinate2D? {
        reticleCoord
            ?? locationService.currentLocation
            ?? NeighborhoodPolygon.named(activeNeighborhoodName, in: polygons)?.center
    }

    // MARK: - In-drop place search

    private func runDropSearch() async {
        guard let center = placeSearchCenter else { return }
        let q = dropSearchQuery
        dropSearchLoading = true
        // A typed search reaches the whole neighborhood you're fenced to; an
        // empty one shows what's right at the pin.
        let found = await PlaceSearch.places(query: q, center: center, radius: 800, maxResults: 20,
                                             fence: fencePolygon)
        // The user kept typing while this was in flight — drop the stale response.
        guard q == dropSearchQuery else { return }
        dropSearchResults = found
        dropSearchLoading = false
    }

    /// Picking a result flies the reticle onto that business and tags it — the
    /// pin is now on the place, ready to confirm with "Drop pin here".
    private func pickDropPlace(_ place: TaggedPlace) {
        dropTaggedPlace = place
        placeReticle(at: place.coordinate)
        dropSearchQuery = ""
        dropSearchResults = []
        dropSearchFocused = false
    }

    private func resetDropSearch() {
        dropTaggedPlace = nil
        dropSearchQuery = ""
        dropSearchResults = []
        dropSearchFocused = false
    }

    /// Back out of the search (tap-outside or Cancel): drop the keyboard + list
    /// and return to the crosshair. Keeps any business already tagged.
    private func dismissDropSearch() {
        dropSearchFocused = false
        dropSearchQuery = ""
        dropSearchResults = []
    }

    private var dropSearchBar: some View {
        HStack(spacing: BTSpacing.sm) {
            HStack(spacing: BTSpacing.sm) {
                Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(Color.btText3)
                TextField("Search for a place", text: $dropSearchQuery)
                    .font(BTFont.body(size: 15)).foregroundStyle(Color.btText)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.words)
                    .focused($dropSearchFocused)
                    .submitLabel(.search)
                if !dropSearchQuery.isEmpty {
                    Button { dropSearchQuery = ""; dropSearchResults = [] } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(Color.btText3)
                    }
                }
            }
            .padding(.horizontal, BTSpacing.md).padding(.vertical, 11)
            .background(Color.btSurface.opacity(0.98))
            .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)

            // iOS-standard: a Cancel appears while typing to back out of search.
            if dropSearchFocused {
                Button("Cancel") { dismissDropSearch() }
                    .font(BTFont.bodySemibold(size: 14))
                    .foregroundStyle(Color.btText)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: dropSearchFocused)
    }

    private var dropSearchResultsCard: some View {
        VStack(spacing: 0) {
            if dropSearchLoading && dropSearchResults.isEmpty {
                ProgressView().tint(Color.btText3)
                    .frame(maxWidth: .infinity).padding(.vertical, BTSpacing.lg)
            } else if dropSearchResults.isEmpty {
                Text(dropSearchQuery.isEmpty ? "Search for a place to pin your post to." : "No places found near you.")
                    .font(BTFont.body(size: 12)).foregroundStyle(Color.btText3)
                    .frame(maxWidth: .infinity).padding(.vertical, BTSpacing.lg)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(dropSearchResults) { place in
                            let ok = inRange(place.coordinate)
                            Button { pickDropPlace(place) } label: {
                                HStack(spacing: BTSpacing.sm) {
                                    Image(systemName: place.symbol)
                                        .font(.system(size: 14)).foregroundStyle(ok ? Color.btHouse : Color.btText3)
                                        .frame(width: 32, height: 32)
                                        .background((ok ? Color.btHouse : Color.btText3).opacity(0.12))
                                        .clipShape(RoundedRectangle(cornerRadius: 9))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(place.name).font(BTFont.bodySemibold(size: 14))
                                            .foregroundStyle(Color.btText).lineLimit(1)
                                        Text(ok ? place.category : "\(place.category) · outside your neighborhood")
                                            .font(BTFont.mono(size: 10))
                                            .foregroundStyle(ok ? Color.btText3 : Color.btWarn)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: ok ? "mappin.and.ellipse" : "location.slash")
                                        .font(.system(size: 13)).foregroundStyle(ok ? Color.btHouse : Color.btWarn)
                                }
                                .padding(.horizontal, BTSpacing.md).padding(.vertical, BTSpacing.sm)
                                .opacity(ok ? 1 : 0.6)
                            }
                            .buttonStyle(.plain)
                            .disabled(!ok)   // in another neighborhood → not pinnable
                            Divider().background(Color.btLine).padding(.leading, 52)
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
        }
        .background(Color.btSurface.opacity(0.98))
        .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
        .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
    }

    // MARK: - Helpers

    /// Location is on and a fix came back, but it is inside no covered
    /// neighborhood (outside the five boroughs, or over water). Mirrors the check
    /// the Feed tab uses for its outside-coverage bar.
    private var outsideCoverage: Bool {
        locationService.permissionState == .granted
            && appState.physicalNeighborhood == nil
            && locationService.currentNeighborhood == nil
            && locationService.neighborhoodResolved
    }

    /// The single active neighborhood (only this one is highlighted). Uses the
    /// viewing neighborhood (reliable locally), falling back to GPS-resolved,
    /// then LES — never highlights two at once.
    /// The neighborhood you're physically in — the postable zone (green outline +
    /// "You're in X"). NOT the one you're browsing: you can drop pins only here.
    private var activeNeighborhoodName: String {
        appState.physicalNeighborhood?.name ?? locationService.currentNeighborhood?.name ?? "Lower East Side"
    }

    private var hereShortCode: String {
        appState.physicalNeighborhood?.shortCode ?? locationService.currentNeighborhood?.shortCode ?? "NYC"
    }

    private func isCurrentNeighborhood(_ polygonName: String) -> Bool {
        polygonName.lowercased() == activeNeighborhoodName.lowercased()
    }

    /// Exact geofence: in-range iff the reticle is inside the SAME polygon(s)
    /// drawn green (the highlighted neighborhood). WYSIWYG — inside the green
    /// outline you can post, outside you can't. If nothing is highlighted we
    /// don't block. Precision is only as good as the bundled polygon shape
    /// (see HANDOFF — swap in the exact NTA polygons to tighten the outline).
    /// The coordinate the pin will drop at: the reticle annotation (falls back
    /// to the region center only before it has been placed).
    private var dropCoordinate: CLLocationCoordinate2D { reticleCoord ?? mapCenter }

    /// Where the pin will ACTUALLY land: a searched business (if tagged) wins over
    /// the reticle, so the geofence + confirm validate the real target — not a
    /// reticle that's mid-fly-animation toward the place.
    private var effectiveDropCoordinate: CLLocationCoordinate2D {
        dropTaggedPlace?.coordinate ?? dropCoordinate
    }

    /// A coordinate is postable iff it sits inside the highlighted (current)
    /// neighborhood polygon. Nothing highlighted → don't block.
    private func inRange(_ c: CLLocationCoordinate2D) -> Bool {
        // Primary fence: the pin must sit inside the SAME polygon the user is
        // physically standing in (captured on drop start). This is purely geometric
        // and never depends on neighborhood-name matching, so it can't silently
        // fail open when Supabase names and bundled NTA names diverge.
        // Both checks allow a short overshoot past the line (see graceMeters):
        // corners sit on boundaries and a pin a block away is still "here".
        if let fence = fencePolygon {
            return fence.containsWithGrace(c)
        }
        // Fallback (no GPS fix, or the user's location wasn't inside any bundled
        // polygon): match by name. Only truly unfenced when nothing matches.
        let highlighted = polygons.filter { isCurrentNeighborhood($0.name) }
        guard !highlighted.isEmpty else { return true }
        return highlighted.contains { $0.containsWithGrace(c) }
    }

    private var dropInRange: Bool { inRange(effectiveDropCoordinate) }

    /// The pin has a real coordinate to drop at: a tagged place, or a reticle
    /// that has been placed and resolved. Until then "Drop pin here" would
    /// drop at a stale or default center.
    private var reticleReady: Bool {
        dropTaggedPlace != nil || (reticleCoord != nil && reticlePoint != nil && pendingReticleTarget == nil)
    }

    private func resetReticle() {
        reticleCoord = nil
        reticlePoint = nil
        pendingReticleTarget = nil
        fencePolygon = nil
    }

    private func snappedCorner(_ coord: CLLocationCoordinate2D) -> String? {
        let here = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        for c in knownCorners {
            let there = CLLocation(latitude: c.coord.latitude, longitude: c.coord.longitude)
            if here.distance(from: there) <= 200 { return c.name }
        }
        return nil
    }

    private var mapPinsTip: some View {
        HStack(alignment: .top, spacing: BTSpacing.sm) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 14))
                .foregroundStyle(Color.btLime)
                .padding(.top, 1)
            (Text("Every pin is a post. ").font(BTFont.bodySemibold(size: 12.5)).foregroundColor(.btText)
             + Text("Tap one to read it, or add your own.")
                .font(BTFont.body(size: 12.5)).foregroundColor(.btText2))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: BTSpacing.sm)
            Button {
                withAnimation { hasSeenMapPinsTip = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.btText3)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, BTSpacing.md)
        .padding(.vertical, BTSpacing.sm)
        .background(Color.btSurface2.opacity(0.97))
        .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLime.opacity(0.35), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
    }

    /// What the confirm button says: it names the next step, not the mechanics.
    private var dropButtonTitle: String {
        if !reticleReady { return "Placing pin..." }
        if !dropInRange { return "Too far" }
        if dropFromCompose { return "Use this spot" }
        if let place = dropTaggedPlace { return "Next: post at \(place.name)" }
        return "Next: write your post"
    }

    private static let outOfRangeNote = "You can only post in the neighborhood you're in."

    /// The panel under the search bar in drop mode: what this step is, how to
    /// do it, and where the pin is sitting right now.
    private var dropModePill: some View {
        let corner = snappedCorner(dropCoordinate)
        // Until the pin has settled there is nothing to judge, so don't flash
        // "Too far" while it is still being placed.
        let inRange = dropInRange || !reticleReady
        return VStack(spacing: 4) {
            if !dropFromCompose {
                Text("STEP 1 OF 2")
                    .font(BTFont.monoBold(size: 9.5)).tracking(1)
                    .foregroundStyle(Color.btText3)
            }
            if let place = dropTaggedPlace {
                // A place was searched → the reticle is on it, tag attached.
                HStack(spacing: BTSpacing.xs) {
                    Image(systemName: place.symbol).font(.system(size: 12)).foregroundStyle(Color.btHouse)
                    Text(place.name)
                        .font(BTFont.bodySemibold(size: 15))
                        .foregroundStyle(Color.btText).lineLimit(1)
                    Button { dropTaggedPlace = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(Color.btText3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(place.name)")
                }
                Text(inRange ? "Your post will be pinned here." : "Too far. " + Self.outOfRangeNote)
                    .font(BTFont.body(size: 12.5))
                    .foregroundStyle(inRange ? Color.btText2 : Color.btWarn)
                    .multilineTextAlignment(.center)
            } else {
                BTIconLabel(icon: .pin, title: inRange ? "Where is this about?" : "Too far", iconSize: 13, spacing: 5)
                    .font(BTFont.bodySemibold(size: 15))
                    .foregroundStyle(inRange ? Color.btText : Color.btWarn)
                Text(inRange ? "Move the map to the spot, or search for a place." : Self.outOfRangeNote)
                    .font(BTFont.body(size: 12.5))
                    .foregroundStyle(inRange ? Color.btText2 : Color.btWarn)
                    .multilineTextAlignment(.center)
                if inRange, let corner {
                    Text(corner)
                        .font(BTFont.monoBold(size: 11))
                        .foregroundStyle(Color.btLime)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, BTSpacing.lg)
        .padding(.vertical, BTSpacing.md)
        // Solid dark panel so it stays legible over the map; the orange text +
        // border carry the too-far warning.
        .background(Color.btSurface.opacity(0.96))
        .overlay(
            RoundedRectangle(cornerRadius: BTRadius.lg)
                .stroke(inRange ? Color.btLine : Color.btWarn, lineWidth: inRange ? 1 : 1.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }

    /// Bottom card shown after tapping a neighborhood: names it + confirms.
    private func selectionCard(_ name: String) -> some View {
        let boro = NeighborhoodDirectory.all.first { NeighborhoodService.sameNeighborhood($0.name, name) }?.borough
        return VStack(alignment: .leading, spacing: BTSpacing.sm) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(BTFont.display(size: 18))
                        .foregroundStyle(Color.btText)
                    HStack(spacing: 5) {
                        if let boro {
                            Text(boro.uppercased())
                                .font(BTFont.monoBold(size: 9))
                                .tracking(1.2)
                                .foregroundStyle(Color.btText3)
                        }
                        // Shown only once the count is known, so a slow or failed
                        // load never displays as "0 talking".
                        if let talking = viewModel.talkingCounts[name] {
                            if boro != nil { Text("·").foregroundStyle(Color.btText3) }
                            Circle().fill(Color.btLime).frame(width: 5, height: 5)
                            Text("\(talking) talking")
                                .font(BTFont.monoBold(size: 9))
                                .tracking(0.8)
                                .foregroundStyle(Color.btLime)
                        }
                    }
                }
                Spacer()
                Button { selectedNeighborhood = nil } label: {   // snap; see select(_:)
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.btText3)
                        .frame(width: 28, height: 28)
                        .background(Color.btSurface2)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            Button { openFeed(name) } label: {
                HStack(spacing: 6) {
                    Text("View \(name) feed")
                        .font(BTFont.bodySemibold(size: 14))
                        .lineLimit(1)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Color.btOnAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, BTSpacing.md)
                .background(Color.btLime)
                .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
            }
            .buttonStyle(.plain)
        }
        .padding(BTSpacing.lg)
        .background(Color.btSurface.opacity(0.98))
        .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
        .overlay(RoundedRectangle(cornerRadius: BTRadius.lg).stroke(Color.btLime.opacity(0.4), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
    }

    /// 0…1 pulse intensity for a pin — session posts use their local counts,
    /// fetched pins use the map's activity fetch.
    private func pinIntensity(for pin: Pin) -> Double {
        if let post = localContent.post(forPinId: pin.id) {
            let a = Double(post.replyCount * 2 + post.upvoteCount + post.downvoteCount)
            return a > 0 ? min((a / 20).squareRoot(), 1) : 0
        }
        return viewModel.intensity(forPinId: pin.id)
    }

    private func openPinDetail(_ pin: Pin) {
        // Session-created street comment first, else the bundled sample post.
        if let post = localContent.post(forPinId: pin.id) {
            selectedPinDetail = PinDetailItem(pin: pin, post: post)
            return
        }
        Task {
            do {
                let postService = PostService()
                if let post = try await postService.fetchPostForPin(pin.id) {
                    selectedPinDetail = PinDetailItem(pin: pin, post: post)
                } else {
                    pinLoadFailed = true   // pin exists but its post couldn't be found
                }
            } catch {
                print("Failed to load post for pin: \(error)")
                pinLoadFailed = true
            }
        }
    }

    /// Tap routing: inside a neighborhood selects it (or opens it if it's
    /// already selected — double-tap-to-confirm); a near-miss snaps to the
    /// closest neighborhood (forgives edge imprecision); a far tap (water,
    /// empty space) clears the selection.
    private func handleTap(at coord: CLLocationCoordinate2D) {
        if let hit = polygons.first(where: { $0.contains(coord) }) {
            if hit.name == selectedNeighborhood {
                openFeed(hit.name)          // second tap on the selected → open
            } else {
                select(hit.name)
            }
            return
        }
        if let near = nearestPolygon(to: coord), near.dist < 250 {
            select(near.name)               // just outside an edge → snap in
        } else if selectedNeighborhood != nil {
            selectedNeighborhood = nil       // snap; see note in select(_:)
        }
    }

    private func select(_ name: String) {
        // Snap the highlight (don't animate it). Animating the stroke/fill
        // restyle across every polygon at the same moment the camera pans is
        // what made selecting a neighborhood feel laggy/stuttery — let ONLY the
        // camera move animate.
        selectedNeighborhood = name
        focus(on: name)                     // zoom-to-fit the neighborhood
        Task { await viewModel.loadTalkingCount(name: name) }
    }

    /// Nearest neighborhood to a coordinate by distance to its outline.
    private func nearestPolygon(to coord: CLLocationCoordinate2D) -> (name: String, dist: CLLocationDistance)? {
        var best: (String, CLLocationDistance)?
        for poly in polygons {
            for ring in poly.rings where ring.count > 2 {
                for p in ring {
                    let d = distance(coord, p)
                    if best == nil || d < best!.1 { best = (poly.name, d) }
                }
            }
        }
        return best.map { (name: $0.0, dist: $0.1) }
    }

    /// Gently pan/zoom so the whole selected neighborhood is in view.
    private func focus(on name: String) {
        guard let poly = polygons.first(where: { $0.name == name }) else { return }
        var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0
        for ring in poly.rings {
            for p in ring {
                minLat = min(minLat, p.latitude);  maxLat = max(maxLat, p.latitude)
                minLng = min(minLng, p.longitude); maxLng = max(maxLng, p.longitude)
            }
        }
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLng + maxLng) / 2),
            span: MKCoordinateSpan(
                latitudeDelta: max((maxLat - minLat) * 1.5, 0.012),
                longitudeDelta: max((maxLng - minLng) * 1.5, 0.010)
            )
        )
        withAnimation(.easeInOut(duration: 0.45)) {
            cameraPosition = .region(region)
        }
    }

    /// Fly the camera to `coord`, then draw the reticle wherever that coordinate
    /// lands on screen (resolved in onMapCameraChange once the move settles).
    /// The camera is biased a touch south so the pin sits above the bottom
    /// panel; where the reticle is drawn always comes from the coordinate, so
    /// that bias can never move the drop point.
    private func placeReticle(at coord: CLLocationCoordinate2D) {
        reticleCoord = coord
        reticlePoint = nil
        pendingReticleTarget = coord
        // Alternate the zoom by an invisible amount so the camera ALWAYS changes,
        // even when it is already on this spot (drop, cancel, drop again). A
        // camera that doesn't change fires no event, and the event is what
        // places the reticle.
        reticleZoomToggle.toggle()
        let latDelta = reticleZoomToggle ? 0.006 : 0.0061
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: coord.latitude - latDelta * 0.12, longitude: coord.longitude),
            span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: 0.005)
        )
        withAnimation(.easeInOut(duration: 0.45)) {
            cameraPosition = .region(region)
        }
        // Safety only: if no camera event has arrived by now (a drag that is
        // still in progress, a slow first render), stop waiting on this target.
        // The camera handler heals the reticle from reticleCoord on the next
        // event, so the button can't stay on "Placing pin..." past that.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let t = pendingReticleTarget,
                  t.latitude == coord.latitude, t.longitude == coord.longitude else { return }
            pendingReticleTarget = nil
        }
    }

    /// Draw the reticle where `coord` is on screen and make that the drop
    /// coordinate. If the user panned the spot off screen mid-placement, draw
    /// it at the default screen point instead and read the coordinate under
    /// that, so the reticle is always visible and always matches the drop.
    private func placeReticlePoint(for coord: CLLocationCoordinate2D, proxy: MapProxy) {
        if let pt = proxy.convert(coord, to: .local),
           mapSize == .zero || CGRect(origin: .zero, size: mapSize).insetBy(dx: 8, dy: 8).contains(pt) {
            reticlePoint = pt
            reticleCoord = coord
        } else {
            let pt = CGPoint(x: mapSize.width / 2, y: mapSize.height * 0.42)
            reticlePoint = pt
            reticleCoord = proxy.convert(pt, from: .local)
        }
    }

    /// Every pin the map should draw: fetched plus session-created, minus any
    /// whose street comment was deleted this session, deduped by id.
    private var visiblePins: [Pin] {
        var seen = Set<UUID>()
        // The marked pin is included even if the map's own fetch hasn't
        // returned it yet, so there is always a marker to show.
        return (viewModel.pins + localContent.pins + [highlightedPin].compactMap { $0 }).filter { pin in
            !edits.deletedPinIds.contains(pin.id) && seen.insert(pin.id).inserted
        }
    }

    /// Whether the marked pin is one of this business's posts.
    private func isHighlighted(_ group: PlaceGroup) -> Bool {
        guard let id = highlightedPin?.id else { return false }
        return group.pins.contains { $0.id == id }
    }

    /// Every pin except the marked one: faded while dropping a pin, and while
    /// one pin is marked, so that one stands out.
    private var otherPinOpacity: Double {
        if viewModel.isDropMode { return 0.3 }
        return highlightedPin != nil ? 0.38 : 1
    }

    /// Businesses with 2+ posts, drawn as one counted marker each.
    private var groupedPlaces: [PlaceGroup] { PlaceGroup.partition(visiblePins).groups }
    /// Everything else: corner pins and businesses with a single post.
    private var singlePins: [Pin] { PlaceGroup.partition(visiblePins).singles }

    /// Posting needs presence: only offer "Say something" when the user is
    /// physically in the business's neighborhood.
    private func canPost(at group: PlaceGroup) -> Bool {
        locationService.permissionState == .granted
            && appState.physicalNeighborhood?.id == group.neighborhoodId
    }

    /// True if the tap landed on a map pin (let the pin's own tap handle it).
    private func isNearPin(_ coord: CLLocationCoordinate2D) -> Bool {
        let here = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        return viewModel.pins.contains {
            here.distance(from: CLLocation(latitude: $0.coordinate.latitude,
                                           longitude: $0.coordinate.longitude)) < 50
        }
    }

    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    /// Open the confirmed neighborhood's feed. Uses cached Supabase neighborhoods
    /// so the ID matches posts in the database.
    private func openFeed(_ name: String) {
        if let cached = neighborhoodCache.neighborhood(named: name) {
            appState.viewingNeighborhood = cached
        } else if let e = NeighborhoodDirectory.all.first(where: { NeighborhoodService.sameNeighborhood($0.name, name) }) {
            appState.viewingNeighborhood = Neighborhood(id: UUID(), name: e.name, shortCode: e.shortCode, borough: e.borough)
        } else {
            return
        }
        selectedNeighborhood = nil
        appState.feedScope = .neighborhood
        appState.selectedTab = 0
    }

}

// MARK: - Pulsating Pin

struct PulsatingPinView: View {
    /// Lime for corner comments, house-blue for business-tagged (Route 2).
    var tint: Color = .btLime
    /// SF Symbol shown inside the core when the pin is a tagged business.
    var symbol: String? = nil
    /// 0…1 activity level (replies×2 + votes, √-scaled, capped). 0 = no pulse,
    /// just the pin; higher = a larger, more visible outward ping.
    var intensity: Double = 0
    @State private var isPulsing = false

    private var level: Double { min(max(intensity, 0), 1) }
    private var coreSize: CGFloat { symbol != nil ? 18 : 10 }
    // Bounded so even a viral post never balloons.
    private var ringMaxScale: CGFloat { 1.0 + CGFloat(level) * 1.6 }   // up to ~2.6×
    private var ringOpacity: Double { 0.18 + level * 0.42 }

    var body: some View {
        ZStack {
            // Invisible hit target
            Circle()
                .fill(Color.clear)
                .frame(width: 44, height: 44)
                .contentShape(Circle())

            // Single clean outward ping — only when the pin has activity.
            if level > 0.001 {
                Circle()
                    .stroke(tint, lineWidth: 2)
                    .frame(width: coreSize + 6, height: coreSize + 6)
                    .scaleEffect(isPulsing ? ringMaxScale : 0.85)
                    .opacity(isPulsing ? 0 : ringOpacity)
                    .allowsHitTesting(false)
            }

            // Core — a plain dot for corners, or a glyph-bearing marker for
            // tagged businesses so the map reads by type at a glance.
            Circle()
                .fill(tint)
                .frame(width: coreSize, height: coreSize)
                .overlay {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.btBg)
                    }
                }
                .allowsHitTesting(false)
        }
        .onAppear { startPulse() }
        .onChange(of: intensity) { _, _ in
            // Drop mode forces intensity to 0. Reset isPulsing so the pulse can
            // re-arm when the user leaves drop mode — otherwise startPulse's
            // `!isPulsing` guard leaves every pin frozen for the rest of the session.
            if level <= 0.001 { isPulsing = false }
            startPulse()
        }
    }

    private func startPulse() {
        guard level > 0.001, !isPulsing else { return }
        withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) {
            isPulsing = true
        }
    }
}

// MARK: - The marked pin

/// The pin (or counted business marker) the person arrived for: larger, ringed,
/// with a slow breathing halo and its corner or place name above it. The same
/// treatment in lime for a corner and house-blue for a business, with or
/// without a count.
struct HighlightedPinMarker: View {
    var tint: Color = .btLime
    /// SF Symbol for a business; nil for a plain corner dot.
    var symbol: String? = nil
    /// Set for a business with several posts: draws the counted capsule.
    var count: Int? = nil
    var label: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    /// Height of the label block. Mirrored by an empty block below the marker so
    /// the marker's center, not the stack's, sits on the coordinate.
    private let labelBlock: CGFloat = 32

    var body: some View {
        VStack(spacing: 0) {
            nameLabel.frame(height: labelBlock, alignment: .bottom)
            marker.frame(width: 64, height: 56)
            Color.clear.frame(height: labelBlock)
        }
        .contentShape(Rectangle())
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                breathing = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    private var accessibilityText: String {
        let what = count.map { "\($0) posts" } ?? "The post you came from"
        return [label, what].compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private var nameLabel: some View {
        if let label, !label.isEmpty {
            VStack(spacing: -1) {
                Text(label.uppercased())
                    .font(BTFont.monoBold(size: 10))
                    .tracking(0.5)
                    .foregroundStyle(Color.btBg)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(tint, in: RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: 220)
                    .shadow(color: .black.opacity(0.6), radius: 6, y: 3)
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(tint)
            }
            .fixedSize()
        }
    }

    private var marker: some View {
        ZStack {
            // Soft halo
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(0.36), tint.opacity(0.12), tint.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: 30))
                .frame(width: 60, height: 60)
                .scaleEffect(breathing ? 1.12 : 0.94)

            if let count {
                HStack(spacing: 4) {
                    Image(systemName: symbol ?? "mappin.circle.fill")
                        .font(.system(size: 12, weight: .bold))
                    Text("\(count)")
                        .font(BTFont.monoBold(size: 14))
                }
                .foregroundStyle(Color.btBg)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(tint, in: Capsule())
                .overlay(Capsule().stroke(Color.btBg, lineWidth: 3).padding(-1.5))
                .overlay(Capsule().stroke(tint.opacity(0.8), lineWidth: 2).padding(-5))
                .shadow(color: tint.opacity(0.7), radius: 7)
            } else {
                let core: CGFloat = symbol != nil ? 24 : 18
                Circle()
                    .stroke(tint.opacity(0.8), lineWidth: 2)
                    .frame(width: core + 16, height: core + 16)
                    .scaleEffect(breathing ? 1.08 : 1)
                Circle()
                    .fill(tint)
                    .frame(width: core, height: core)
                    .overlay {
                        if let symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color.btBg)
                        }
                    }
                    .overlay(Circle().stroke(Color.btBg, lineWidth: 3).padding(-1.5))
                    .shadow(color: tint.opacity(0.75), radius: 7)
            }
        }
    }
}

// MARK: - House-blue "you are here" dot

struct HouseBlueDot: View {
    @State private var isPulsing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.btHouse.opacity(0.18))
                .frame(width: 30, height: 30)
                .scaleEffect(isPulsing ? 1.7 : 1.0)
                .opacity(isPulsing ? 0 : 0.6)
            Circle()
                .fill(Color.btHouse)
                .frame(width: 14, height: 14)
                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                .shadow(color: Color.btHouse.opacity(0.6), radius: 4)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: false)) {
                isPulsing = true
            }
        }
    }
}

#Preview {
    MapTabView()
        .environment(AppState())
        .environment(LocationService())
        .environment(LocalContentStore())
        .environment(NeighborhoodCache())
        .preferredColorScheme(.dark)
}
