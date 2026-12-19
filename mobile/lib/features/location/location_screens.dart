import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/family_repository.dart';
import '../family/kinship.dart';
import 'location.dart';
import 'map_pins.dart';
import 'package:hally/core/design/icons.dart';

/// Where the map opens when nobody has a position yet (Istanbul).
const _fallbackCenter = (lat: 41.0151, lng: 28.9795);

/// What the map shows. The real map is a platform view, so tests swap [familyMapViewProvider].
class MapViewSpec {
  const MapViewSpec({
    this.people = const [],
    this.places = const [],
    required this.center,
    this.zoom = 13,
    this.focus,
    this.onCenterChanged,
    this.bottomPadding = 0,
    this.onPersonTap,
    this.onPlaceTap,
  });

  final List<LocationPerson> people;
  final List<SavedPlace> places;
  final ({double lat, double lng}) center;
  final double zoom;

  /// The map moves here whenever it changes (tapping a person in the list).
  final ValueNotifier<({double lat, double lng})?>? focus;

  /// The camera's centre after each move (the place editor's pin).
  final void Function(double lat, double lng)? onCenterChanged;
  final double bottomPadding;

  /// Tapping a person's pin or a place's label on the family map. Without [onPlaceTap] places are only circles
  /// (the place editor).
  final void Function(LocationPerson person)? onPersonTap;
  final void Function(SavedPlace place)? onPlaceTap;
}

typedef MapViewBuilder = Widget Function(BuildContext context, MapViewSpec spec);

final familyMapViewProvider = Provider<MapViewBuilder>((ref) => (context, spec) => _MapOrNotice(spec: spec));

/// False when this Android build has no Google Maps key: the native map would close the app, so we show a notice.
/// iPhone draws a blank map without a key instead of crashing, so it always tries.
final mapsKeyAvailableProvider = FutureProvider<bool>((ref) async {
  if (kIsWeb || !Platform.isAndroid) return true;
  try {
    return await const MethodChannel('hally/maps').invokeMethod<bool>('hasKey') ?? false;
  } catch (_) {
    return false;
  }
});

class _MapOrNotice extends ConsumerWidget {
  const _MapOrNotice({required this.spec});

  final MapViewSpec spec;

  @override
  Widget build(BuildContext context, WidgetRef ref) => switch (ref.watch(mapsKeyAvailableProvider)) {
        AsyncData(value: true) => _GoogleFamilyMap(spec: spec),
        AsyncData() || AsyncError() => MapUnavailableNotice(bottomPadding: spec.bottomPadding),
        _ => ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest),
      };
}

/// Where the map would be, when the app was built without a Google Maps key. Everything else on the screen works.
class MapUnavailableNotice extends StatelessWidget {
  const MapUnavailableNotice({super.key, this.bottomPadding = 0});

  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ColoredBox(
      key: const Key('location.noMap'),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.lg, HallySpace.lg, bottomPadding + HallySpace.lg),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(HallyIcons.mapTrifold, size: 48, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: HallySpace.sm),
            Text(l10n.locMapUnavailable, textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.xs),
            Text(l10n.locMapUnavailableBody,
                textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }
}

class _GoogleFamilyMap extends StatefulWidget {
  const _GoogleFamilyMap({required this.spec});

  final MapViewSpec spec;

  @override
  State<_GoogleFamilyMap> createState() => _GoogleFamilyMapState();
}

class _GoogleFamilyMapState extends State<_GoogleFamilyMap> {
  GoogleMapController? _controller;

  /// Marker bitmaps, drawn once per look ("person|Deniz|false", "place|🏫|Okul").
  final _icons = <String, BitmapDescriptor>{};
  final _drawing = <String>{};

  BitmapDescriptor? _icon(String key, Size size, void Function(Canvas canvas) paint) {
    final done = _icons[key];
    if (done != null || !_drawing.add(key)) return done;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    MapPins.png(size, ratio, paint).then((bytes) {
      if (!mounted) return;
      setState(() => _icons[key] = BitmapDescriptor.bytes(bytes, imagePixelRatio: ratio));
    });
    return null;
  }

  @override
  void initState() {
    super.initState();
    widget.spec.focus?.addListener(_moveToFocus);
  }

  @override
  void dispose() {
    widget.spec.focus?.removeListener(_moveToFocus);
    super.dispose();
  }

  void _moveToFocus() {
    final f = widget.spec.focus?.value;
    if (f != null) _controller?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(f.lat, f.lng), 15));
  }

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    LatLng? center;
    return GoogleMap(
      initialCameraPosition: CameraPosition(target: LatLng(spec.center.lat, spec.center.lng), zoom: spec.zoom),
      onMapCreated: (c) => _controller = c,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      mapToolbarEnabled: false,
      padding: EdgeInsets.only(bottom: spec.bottomPadding),
      onCameraMove: spec.onCenterChanged == null ? null : (p) => center = p.target,
      onCameraIdle: spec.onCenterChanged == null ? null : () => center == null ? null : spec.onCenterChanged!(center!.latitude, center!.longitude),
      markers: {
        for (final p in spec.people.where((p) => p.hasPosition))
          Marker(
            markerId: MarkerId('person.${p.id}'),
            position: LatLng(p.latitude!, p.longitude!),
            icon: _icon('person|${p.name}|${p.me}', MapPins.personSize, (c) => MapPins.paintPerson(c, name: p.name, me: p.me)) ??
                BitmapDescriptor.defaultMarkerWithHue(340),
            zIndexInt: p.me ? 1 : 2,
            consumeTapEvents: spec.onPersonTap != null,
            onTap: spec.onPersonTap == null ? null : () => spec.onPersonTap!(p),
          ),
        if (spec.onPlaceTap != null)
          for (final place in spec.places)
            if (_icon('place|${place.emoji}|${place.name}', MapPins.placeSize(place.emoji, place.name),
                    (c) => MapPins.paintPlace(c, emoji: place.emoji, name: place.name))
                case final icon?)
              Marker(
                markerId: MarkerId('place.${place.id}'),
                position: LatLng(place.latitude, place.longitude),
                icon: icon,
                anchor: MapPins.placeAnchor,
                consumeTapEvents: true,
                onTap: () => spec.onPlaceTap!(place),
              ),
      },
      circles: {
        for (final place in spec.places)
          Circle(
            circleId: CircleId(place.id ?? 'new'),
            center: LatLng(place.latitude, place.longitude),
            radius: place.radiusMeters.toDouble(),
            fillColor: HallyColors.cherry.withValues(alpha: 0.12),
            strokeColor: HallyColors.cherry,
            strokeWidth: 2,
          ),
      },
    );
  }
}

/// "Yol tarifi": opens turn-by-turn directions to a point in the phone's maps app (Google Maps on Android, Apple
/// Maps on iPhone), falling back to Google Maps on the web. Tests replace it.
typedef DirectionsLauncher = Future<void> Function(double lat, double lng);

final directionsLauncherProvider = Provider<DirectionsLauncher>((ref) => (lat, lng) async {
      final web = Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving');
      final app = Platform.isIOS ? Uri.parse('https://maps.apple.com/?daddr=$lat,$lng&dirflg=d') : Uri.parse('google.navigation:q=$lat,$lng');
      try {
        if (await launchUrl(app, mode: LaunchMode.externalApplication)) return;
      } catch (_) {
        // No maps app for that link: the web page below still gives directions.
      }
      await launchUrl(web, mode: LaunchMode.externalApplication);
    });

class _DirectionsButton extends ConsumerWidget {
  const _DirectionsButton({super.key, required this.lat, required this.lng});

  final double lat;
  final double lng;

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
        tooltip: AppLocalizations.of(context).locDirections,
        color: HallyColors.accent(HallyColors.cherry, Theme.of(context).brightness),
        icon: const Icon(HallyIcons.signpost),
        onPressed: () => ref.read(directionsLauncherProvider)(lat, lng),
      );
}

/// "Babaanne", "Hala" or "Bakıcı" beside a non-parent member's name; null for parents and children.
String? roleTag(AppLocalizations l10n, LocationPerson p) {
  if (p.isChild || p.isParent) return null;
  return p.kinship != null ? kinshipLabel(l10n, p.kinship) : l10n.roleCaregiver;
}

/// "Ayşe · Babaanne", "Güler · Konumum", "Deniz".
String personTitle(AppLocalizations l10n, LocationPerson p) {
  final tag = p.me ? l10n.locMe : roleTag(l10n, p);
  return tag == null ? p.firstName : '${p.firstName} · $tag';
}

/// "3 dk önce", "şimdi".
String agoText(AppLocalizations l10n, DateTime at, DateTime now) {
  final d = now.difference(at);
  if (d.inMinutes < 1) return l10n.locJustNow;
  if (d.inMinutes < 60) return l10n.locMinutesAgo(d.inMinutes);
  return l10n.locHoursAgo(d.inHours);
}

/// The second line of a person on the map list.
String personLine(AppLocalizations l10n, String locale, LocationPerson p, FamilyLocations map, DateTime now) {
  if (p.elder && p.consent == 'pending') return l10n.locElderPending;
  if (p.elder && p.consent == 'no') return l10n.locElderDeclined;
  if (!p.sharing) return l10n.locSharingOff;
  if (!p.hasPosition) return l10n.locNoPosition;
  final parts = <String>[];
  if (map.place(p.placeId) case final place?) {
    parts.add('${place.emoji} ${place.name}');
    if (p.placeSince != null) parts.add(l10n.locArrivedAt(DateFormat.Hm(locale).format(p.placeSince!)));
  }
  if (p.until != null) {
    final left = p.until!.difference(now).inMinutes;
    parts.add(left < 120 ? l10n.locMinutesLeft(left.clamp(1, 120)) : l10n.locUntil(DateFormat.Hm(locale).format(p.until!)));
  }
  return parts.isEmpty ? l10n.locSharingOn : parts.join(' · ');
}

({double lat, double lng}) _centerOf(FamilyLocations map) {
  final me = map.me;
  if (me != null && me.hasPosition) return (lat: me.latitude!, lng: me.longitude!);
  final any = map.people.where((p) => p.hasPosition).firstOrNull;
  if (any != null) return (lat: any.latitude!, lng: any.longitude!);
  final place = map.places.firstOrNull;
  if (place != null) return (lat: place.latitude, lng: place.longitude);
  return _fallbackCenter;
}

/// Aile → Harita: the map with everyone who shares, the saved places, and the list under it.
class FamilyMapScreen extends ConsumerStatefulWidget {
  const FamilyMapScreen({super.key});

  @override
  ConsumerState<FamilyMapScreen> createState() => _FamilyMapScreenState();
}

class _FamilyMapScreenState extends ConsumerState<FamilyMapScreen> {
  final _focus = ValueNotifier<({double lat, double lng})?>(null);

  /// The pin tapped on the map (`person:ID` or `place:ID`), shown as a card with "Yol tarifi".
  String? _selected;

  Widget? _selectedCard(BuildContext context, FamilyLocations map) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final sel = _selected;
    if (sel == null) return null;
    void close() => setState(() => _selected = null);
    if (sel.startsWith('person:')) {
      final p = map.people.where((p) => 'person:${p.id}' == sel && p.hasPosition).firstOrNull;
      if (p == null) return null;
      return _PinCard(
        leading: HallyAvatar(name: p.name, size: 44),
        title: personTitle(l10n, p),
        subtitle: [
          personLine(l10n, locale, p, map, DateTime.now()),
          if (p.positionAt != null) agoText(l10n, p.positionAt!, DateTime.now()),
        ].join(' · '),
        lat: p.latitude!,
        lng: p.longitude!,
        directions: !p.me,
        onClose: close,
      );
    }
    final place = map.places.where((x) => 'place:${x.id}' == sel).firstOrNull;
    if (place == null) return null;
    final here = map.people.where((p) => p.placeId == place.id).map((p) => p.firstName).join(', ');
    return _PinCard(
      leading: Text(place.emoji, style: const TextStyle(fontSize: 30)),
      title: place.name,
      subtitle: here.isEmpty ? l10n.locPlaces : here,
      lat: place.latitude,
      lng: place.longitude,
      directions: true,
      onClose: close,
    );
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final parent = !ref.watch(isCaregiverProvider);
    final data = ref.watch(familyLocationsProvider(familyId));
    final height = MediaQuery.sizeOf(context).height;
    // The map is light in both themes: the clock and battery above it must stay dark.
    final overMap = data.hasValue || Theme.of(context).brightness == Brightness.light;
    final page = Scaffold(
      body: data.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(familyLocationsProvider(familyId))),
        data: (map) => Stack(
          children: [
            Positioned.fill(
              child: ref.watch(familyMapViewProvider)(
                context,
                MapViewSpec(
                  people: map.people,
                  places: map.places,
                  center: _centerOf(map),
                  focus: _focus,
                  bottomPadding: height * 0.4,
                  onPersonTap: (p) => setState(() => _selected = 'person:${p.id}'),
                  onPlaceTap: (place) => setState(() => _selected = 'place:${place.id}'),
                ),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(HallySpace.md),
                child: Row(
                  children: [
                    _MapChip(
                      key: const Key('map.back'),
                      onTap: () => context.pop(),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(HallyIcons.caretLeft),
                        Text(l10n.locTitle, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(width: 6),
                      ]),
                    ),
                    const Spacer(),
                    _MapChip(key: const Key('map.me'), onTap: () => context.push('/map/me'), child: const Icon(HallyIcons.slidersHorizontal)),
                    if (parent) ...[
                      const SizedBox(width: HallySpace.sm),
                      _MapChip(
                          key: const Key('map.addPlace'), onTap: () => context.push('/map/place'), child: const Icon(HallyIcons.mapPinPlus)),
                    ],
                  ],
                ),
              ),
            ),
            DraggableScrollableSheet(
              initialChildSize: 0.42,
              minChildSize: 0.18,
              maxChildSize: 0.88,
              builder: (context, scroll) => _MapSheet(map: map, familyId: familyId, parent: parent, scroll: scroll, focus: _focus),
            ),
            if (_selectedCard(context, map) case final card?)
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, 64 + HallySpace.sm, HallySpace.md, 0),
                  child: card,
                ),
              ),
          ],
        ),
      ),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(value: overMap ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light, child: page);
  }
}

/// The card over the map for a tapped pin: who or what it is, and one big "Yol tarifi" button.
class _PinCard extends ConsumerWidget {
  const _PinCard({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.lat,
    required this.lng,
    required this.directions,
    required this.onClose,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final double lat;
  final double lng;
  final bool directions;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return Material(
      key: const Key('map.selected'),
      color: theme.colorScheme.surface,
      elevation: 8,
      shadowColor: Colors.black38,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.xs, HallySpace.sm),
        child: Row(
          children: [
            leading,
            const SizedBox(width: HallySpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(subtitle, style: theme.textTheme.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            if (directions)
              FilledButton.icon(
                key: const Key('map.selected.directions'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 14)),
                onPressed: () => ref.read(directionsLauncherProvider)(lat, lng),
                icon: const Icon(HallyIcons.signpost, size: 20),
                label: Text(l10n.locDirections),
              ),
            IconButton(
              key: const Key('map.selected.close'),
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              icon: const Icon(HallyIcons.x),
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }
}

class _MapChip extends StatelessWidget {
  const _MapChip({super.key, required this.child, required this.onTap});

  final Widget child;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 3,
        shadowColor: Colors.black26,
        borderRadius: BorderRadius.circular(15),
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.all(10), child: child),
        ),
      );
}

class _MapSheet extends ConsumerWidget {
  const _MapSheet({required this.map, required this.familyId, required this.parent, required this.scroll, required this.focus});

  final FamilyLocations map;
  final String familyId;
  final bool parent;
  final ScrollController scroll;
  final ValueNotifier<({double lat, double lng})?> focus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final now = DateTime.now();
    return Material(
      color: theme.colorScheme.surface,
      elevation: 12,
      shadowColor: Colors.black38,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      clipBehavior: Clip.antiAlias,
      child: ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xl),
        children: [
          Center(
            child: Container(width: 44, height: 5, decoration: BoxDecoration(color: theme.dividerColor, borderRadius: BorderRadius.circular(3))),
          ),
          for (final p in map.people)
            ListTile(
              key: Key('map.person.${p.id}'),
              contentPadding: EdgeInsets.zero,
              leading: Opacity(opacity: p.sharing ? 1 : 0.45, child: HallyAvatar(name: p.name, size: 42)),
              title: Text(personTitle(l10n, p), style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(personLine(l10n, locale, p, map, now), maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (p.hasPosition)
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (p.batteryPercent != null) Text('🔋 ${p.batteryPercent}%', style: theme.textTheme.bodySmall),
                        if (p.positionAt != null) Text(agoText(l10n, p.positionAt!, now), style: theme.textTheme.bodySmall),
                      ],
                    ),
                  if (p.hasPosition && !p.me) _DirectionsButton(key: Key('map.directions.${p.id}'), lat: p.latitude!, lng: p.longitude!),
                  if (parent && p.isChild)
                    IconButton(
                      key: Key('map.child.${p.id}'),
                      tooltip: l10n.locChildShare,
                      icon: const Icon(HallyIcons.slidersHorizontal),
                      onPressed: () => showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        showDragHandle: true,
                        builder: (_) => ChildShareSheet(familyId: familyId, child: p, map: map),
                      ),
                    ),
                ],
              ),
              onTap: p.me
                  ? () => context.push('/map/me')
                  : p.hasPosition
                      ? () => focus.value = (lat: p.latitude!, lng: p.longitude!)
                      : null,
            ),
          HallySectionHeader(title: l10n.locPlaces, count: map.places.isEmpty ? null : map.places.length),
          if (map.places.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: HallySpace.sm),
              child: Text(l10n.locNoPlaces, style: theme.textTheme.bodyMedium),
            ),
          for (final place in map.places)
            ListTile(
              key: Key('map.place.${place.id}'),
              contentPadding: EdgeInsets.zero,
              leading: Text(place.emoji, style: const TextStyle(fontSize: 26)),
              title: Text(place.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(map.people.where((p) => p.placeId == place.id).map((p) => p.firstName).join(', ')),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                _DirectionsButton(key: Key('map.directions.${place.id}'), lat: place.latitude, lng: place.longitude),
                if (parent) const Icon(HallyIcons.caretRight),
              ]),
              onTap: parent ? () => context.push('/map/place', extra: place) : () => focus.value = (lat: place.latitude, lng: place.longitude),
            ),
          if (parent && map.places.isEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const Key('map.addPlaceInline'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: () => context.push('/map/place'),
                icon: const Icon(HallyIcons.mapPinPlus),
                label: Text(l10n.locAddPlace),
              ),
            ),
        ],
      ),
    );
  }
}

/// Non-parent members (caregivers and family members) a person can let see them.
List<LocationPerson> _others(FamilyLocations map) => map.people.where((p) => !p.isChild && !p.isParent && !p.me).toList();

/// "Kimler görsün?": parents always, then one switch per caregiver or family member.
class _AudienceCard extends StatelessWidget {
  const _AudienceCard({required this.others, required this.chosen, required this.onChanged, required this.forChild});

  final List<LocationPerson> others;
  final Set<String> chosen;
  final void Function(String id, bool on) onChanged;
  final bool forChild;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          ListTile(
            title: Text(l10n.locParents, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(l10n.locParentsAlways),
            trailing: HallyPill(label: l10n.locOn, color: HallyColors.powder),
          ),
          for (final o in others)
            SwitchListTile(
              key: Key('loc.audience.${o.id}'),
              value: chosen.contains(o.id),
              onChanged: (v) => onChanged(o.id, v),
              title: Text(roleTag(l10n, o) == null ? o.name : '${o.name} · ${roleTag(l10n, o)}', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(forChild ? l10n.locOtherSeesChild : l10n.locOtherSeesMe),
            ),
          if (others.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.md),
              child: Text(l10n.locNoOthers, style: Theme.of(context).textTheme.bodySmall),
            ),
        ],
      ),
    );
  }
}

class _PrivacyNote extends StatelessWidget {
  const _PrivacyNote();

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    return Container(
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.mist, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(HallyIcons.lock, size: 18, color: HallyColors.readableOn(HallyColors.mist, b)),
        const SizedBox(width: HallySpace.sm),
        Expanded(child: Text(AppLocalizations.of(context).locPrivacy, style: TextStyle(color: HallyColors.readableOn(HallyColors.mist, b)))),
      ]),
    );
  }
}

Future<bool> _askPermission(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  if (await ref.read(positionSourceProvider).ensurePermission()) return true;
  messenger.showSnackBar(SnackBar(
    content: Text(l10n.locPermissionDenied),
    action: SnackBarAction(label: l10n.locOpenSettings, onPressed: Geolocator.openAppSettings),
  ));
  return false;
}

/// "Konumum": share on/off, for how long, and which caregivers or family members see it.
class MyLocationScreen extends ConsumerStatefulWidget {
  const MyLocationScreen({super.key});

  @override
  ConsumerState<MyLocationScreen> createState() => _MyLocationScreenState();
}

class _MyLocationScreenState extends ConsumerState<MyLocationScreen> {
  ShareDuration _duration = ShareDuration.always;
  Set<String>? _audience;
  bool _busy = false;

  Future<void> _save(String familyId, {required bool enabled}) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (enabled && !await _askPermission(context, ref)) return;
    setState(() => _busy = true);
    try {
      await ref.read(locationRepositoryProvider).setMine(familyId, enabled: enabled, duration: _duration, visibleTo: (_audience ?? {}).toList());
      final reporter = ref.read(adultLocationReporterProvider);
      if (enabled) {
        await reporter?.stop();
        unawaited(reporter?.start());
      } else {
        await reporter?.stop();
      }
      ref.invalidate(familyLocationsProvider(familyId));
    } on ApiException {
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final data = ref.watch(familyLocationsProvider(familyId));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.locMe)),
      body: data.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(familyLocationsProvider(familyId))),
        data: (map) {
          final me = map.me;
          final sharing = me?.sharing ?? false;
          _audience ??= {...?me?.visibleTo};
          if (me?.until != null && !_busy) {
            _duration = me!.until!.difference(DateTime.now()).inMinutes <= 60 ? ShareDuration.hour : ShareDuration.today;
          }
          return ListView(
            padding: const EdgeInsets.all(HallySpace.md),
            children: [
              Card(
                margin: EdgeInsets.zero,
                child: SwitchListTile(
                  key: const Key('loc.share'),
                  value: sharing,
                  onChanged: _busy ? null : (v) => _save(familyId, enabled: v),
                  title: Text(l10n.locShareMine, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(l10n.locShareMineBody),
                ),
              ),
              const SizedBox(height: HallySpace.md),
              Text(l10n.locHowLong, style: theme.textTheme.labelLarge),
              const SizedBox(height: HallySpace.sm),
              SegmentedButton<ShareDuration>(
                key: const Key('loc.duration'),
                segments: [
                  ButtonSegment(value: ShareDuration.hour, label: HallySegmentLabel(l10n.locHour)),
                  ButtonSegment(value: ShareDuration.today, label: HallySegmentLabel(l10n.locToday)),
                  ButtonSegment(value: ShareDuration.always, label: HallySegmentLabel(l10n.locAlways)),
                ],
                selected: {_duration},
                showSelectedIcon: false,
                onSelectionChanged: (s) {
                  setState(() => _duration = s.first);
                  if (sharing) _save(familyId, enabled: true);
                },
              ),
              const SizedBox(height: HallySpace.md),
              Text(l10n.locWhoSees, style: theme.textTheme.labelLarge),
              const SizedBox(height: HallySpace.sm),
              _AudienceCard(
                others: _others(map),
                chosen: _audience!,
                forChild: false,
                onChanged: (id, on) {
                  setState(() => on ? _audience!.add(id) : _audience!.remove(id));
                  if (sharing) _save(familyId, enabled: true);
                },
              ),
              const SizedBox(height: HallySpace.md),
              Row(children: [
                Flexible(child: Text(l10n.locBackground, style: theme.textTheme.labelLarge)),
                const SizedBox(width: HallySpace.sm),
                HallyPill(label: l10n.locSoon, color: HallyColors.butter),
              ]),
              const SizedBox(height: HallySpace.sm),
              Card(
                margin: EdgeInsets.zero,
                child: SwitchListTile(
                  value: false,
                  onChanged: null,
                  title: Text(l10n.locBackgroundTitle, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(l10n.locBackgroundBody),
                ),
              ),
              const SizedBox(height: HallySpace.md),
              const _PrivacyNote(),
            ],
          );
        },
      ),
    );
  }
}

/// A parent turns a child's sharing on or off and picks which caregivers or family members see the child.
class ChildShareSheet extends ConsumerStatefulWidget {
  const ChildShareSheet({super.key, required this.familyId, required this.child, required this.map});

  final String familyId;
  final LocationPerson child;
  final FamilyLocations map;

  @override
  ConsumerState<ChildShareSheet> createState() => _ChildShareSheetState();
}

class _ChildShareSheetState extends ConsumerState<ChildShareSheet> {
  late bool _on = widget.child.sharing;
  late final Set<String> _audience = {...?widget.child.visibleTo};

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(locationRepositoryProvider).setChild(widget.familyId, widget.child.id, enabled: _on, visibleTo: _audience.toList());
      ref.invalidate(familyLocationsProvider(widget.familyId));
    } on ApiException {
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.child.firstName, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: HallySpace.sm),
            Card(
              margin: EdgeInsets.zero,
              child: SwitchListTile(
                key: const Key('loc.childShare'),
                value: _on,
                onChanged: (v) {
                  setState(() => _on = v);
                  _save();
                },
                title: Text(l10n.locChildShare, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(widget.child.elder ? l10n.locElderShareBody : l10n.locChildShareBody),
              ),
            ),
            const SizedBox(height: HallySpace.md),
            Text(l10n.locWhoSees, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: HallySpace.sm),
            _AudienceCard(
              others: _others(widget.map),
              chosen: _audience,
              forChild: true,
              onChanged: (id, on) {
                setState(() => on ? _audience.add(id) : _audience.remove(id));
                _save();
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Add or edit a place: move the map under the pin, name it, pick the radius and whose arrivals to hear about.
class PlaceEditScreen extends ConsumerStatefulWidget {
  const PlaceEditScreen({super.key, this.place});

  final SavedPlace? place;

  @override
  ConsumerState<PlaceEditScreen> createState() => _PlaceEditScreenState();
}

class _PlaceEditScreenState extends ConsumerState<PlaceEditScreen> {
  static const _emojis = ['🏠', '🏫', '⚽', '🎵', '👵', '🏥', '📍'];
  static const _radii = [100, 200, 400];

  late final _name = TextEditingController(text: widget.place?.name ?? '');
  late String _emoji = widget.place?.emoji ?? '🏠';
  late int _radius = widget.place?.radiusMeters ?? 200;
  late final Set<String> _watch = {...?widget.place?.watchIds};
  late bool _arrive = widget.place?.notifyArrive ?? true;
  late bool _leave = widget.place?.notifyLeave ?? true;
  ({double lat, double lng})? _center;
  ({double lat, double lng})? _start;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.place case final p?) {
      _start = _center = (lat: p.latitude, lng: p.longitude);
    } else {
      _locate();
    }
  }

  /// A new place opens where the phone is (when allowed), otherwise where the family is.
  Future<void> _locate() async {
    final source = ref.read(positionSourceProvider);
    final fix = await source.ensurePermission() ? await source.current() : null;
    if (!mounted) return;
    setState(() => _start = _center = fix == null ? null : (lat: fix.latitude, lng: fix.longitude));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save(String familyId) async {
    final center = _center;
    if (center == null || _name.text.trim().isEmpty) return;
    setState(() => _busy = true);
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(locationRepositoryProvider).savePlace(
          familyId,
          SavedPlace(
            id: widget.place?.id,
            name: _name.text.trim(),
            emoji: _emoji,
            latitude: center.lat,
            longitude: center.lng,
            radiusMeters: _radius,
            watchIds: _watch.toList(),
            notifyArrive: _arrive,
            notifyLeave: _leave,
          ));
      ref.invalidate(familyLocationsProvider(familyId));
      if (mounted) context.pop();
    } on ApiException {
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(String familyId) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(locationRepositoryProvider).deletePlace(familyId, widget.place!.id!);
      ref.invalidate(familyLocationsProvider(familyId));
      if (mounted) context.pop();
    } on ApiException {
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final map = ref.watch(familyLocationsProvider(familyId)).value ?? const FamilyLocations();
    final start = _start ?? _centerOf(map);
    final center = _center ?? start;
    final draft = SavedPlace(name: '', latitude: center.lat, longitude: center.lng, radiusMeters: _radius);
    return Scaffold(
      appBar: AppBar(title: Text(widget.place == null ? l10n.locAddPlace : l10n.locEditPlace)),
      body: ListView(
        children: [
          SizedBox(
            height: 300,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: KeyedSubtree(
                    key: ValueKey(start),
                    child: ref.watch(familyMapViewProvider)(
                      context,
                      MapViewSpec(
                        center: start,
                        zoom: 15,
                        places: [draft],
                        onCenterChanged: (lat, lng) => setState(() => _center = (lat: lat, lng: lng)),
                      ),
                    ),
                  ),
                ),
                IgnorePointer(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 40),
                    child: Text(_emoji, style: const TextStyle(fontSize: 34)),
                  ),
                ),
                Positioned(
                  bottom: 10,
                  child: IgnorePointer(child: HallyPill(label: l10n.locMoveMapHint, color: HallyColors.mist)),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(HallySpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('place.name'),
                  controller: _name,
                  maxLength: 40,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(labelText: l10n.locPlaceName, counterText: ''),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: HallySpace.sm),
                Wrap(spacing: 6, children: [
                  for (final e in _emojis)
                    ChoiceChip(
                        label: Text(e, style: const TextStyle(fontSize: 18)), selected: _emoji == e, onSelected: (_) => setState(() => _emoji = e)),
                ]),
                const SizedBox(height: HallySpace.md),
                Text(l10n.locRadius, style: theme.textTheme.labelLarge),
                const SizedBox(height: HallySpace.sm),
                SegmentedButton<int>(
                  segments: [for (final r in _radii) ButtonSegment(value: r, label: HallySegmentLabel('$r m'))],
                  selected: {_radii.contains(_radius) ? _radius : 200},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _radius = s.first),
                ),
                const SizedBox(height: HallySpace.md),
                Text(l10n.locNotifyWho, style: theme.textTheme.labelLarge),
                const SizedBox(height: HallySpace.sm),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final p in map.people.where((p) => !p.me))
                    FilterChip(
                      key: Key('place.watch.${p.id}'),
                      label: Text(p.firstName),
                      selected: _watch.contains(p.id),
                      onSelected: (v) => setState(() => v ? _watch.add(p.id) : _watch.remove(p.id)),
                    ),
                ]),
                const SizedBox(height: HallySpace.sm),
                Card(
                  margin: EdgeInsets.zero,
                  child: Column(children: [
                    SwitchListTile(value: _arrive, onChanged: (v) => setState(() => _arrive = v), title: Text(l10n.locNotifyArrive)),
                    SwitchListTile(value: _leave, onChanged: (v) => setState(() => _leave = v), title: Text(l10n.locNotifyLeave)),
                  ]),
                ),
                const SizedBox(height: HallySpace.lg),
                FilledButton(
                  key: const Key('place.save'),
                  onPressed: _busy || _name.text.trim().isEmpty ? null : () => _save(familyId),
                  child: Text(l10n.locSave),
                ),
                if (widget.place?.id != null) ...[
                  const SizedBox(height: HallySpace.sm),
                  TextButton.icon(
                    key: const Key('place.delete'),
                    onPressed: () => _delete(familyId),
                    icon: const Icon(HallyIcons.trash),
                    label: Text(l10n.locDeletePlace),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The child's phone: "Konumun ailenle paylaşılıyor" whenever a parent turned sharing on, plus the family's places.
class KidLocationCard extends ConsumerWidget {
  const KidLocationCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(childLocationProvider).value;
    if (view == null || !view.sharing) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final b = Theme.of(context).brightness;
    final fg = HallyColors.readableOn(HallyColors.powder, b);
    return Container(
      key: const Key('kid.location'),
      margin: const EdgeInsets.only(bottom: HallySpace.md),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.powder, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(HallyIcons.mapPin, color: fg),
            const SizedBox(width: HallySpace.sm),
            Expanded(child: Text(l10n.kidLocationShared, style: TextStyle(color: fg, fontWeight: FontWeight.w600))),
          ]),
          for (final p in view.places.where((p) => p.here || p.alerts))
            Padding(
              padding: const EdgeInsets.only(top: HallySpace.sm),
              child: Text('${p.emoji} ${p.name} · ${p.here ? l10n.kidPlaceHere : l10n.kidPlaceAlerts}', style: TextStyle(color: fg)),
            ),
        ],
      ),
    );
  }
}

/// Reports this phone's position while the app is open (phase 1: no background location). An adult reports when
/// their own sharing is on; a child phone when a parent turned the child's sharing on.
class LocationReporterScope extends ConsumerStatefulWidget {
  const LocationReporterScope({super.key, required this.child, this.kid = false});

  final Widget child;
  final bool kid;

  @override
  ConsumerState<LocationReporterScope> createState() => _LocationReporterScopeState();
}

class _LocationReporterScopeState extends ConsumerState<LocationReporterScope> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    // The reporter providers stop themselves when they are disposed.
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  LocationReporter? get _reporter => widget.kid ? ref.read(kidLocationReporterProvider) : ref.read(adultLocationReporterProvider);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _check();
    } else if (state == AppLifecycleState.paused) {
      _reporter?.stop();
    }
  }

  Future<void> _check() async {
    try {
      bool sharing;
      if (widget.kid) {
        ref.invalidate(childLocationProvider);
        sharing = (await ref.read(childLocationProvider.future)).sharing;
      } else {
        final familyId = ref.read(meProvider).value?.primaryFamily?.id;
        if (familyId == null) return;
        sharing = (await ref.read(locationRepositoryProvider).map(familyId)).me?.sharing ?? false;
      }
      if (!mounted) return;
      if (sharing) {
        await _reporter?.start();
      } else {
        await _reporter?.stop();
      }
    } catch (_) {
      // Offline or signed out: try again on the next resume.
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

final adultLocationReporterProvider = Provider<LocationReporter?>((ref) {
  final familyId = ref.watch(meProvider.select((m) => m.value?.primaryFamily?.id));
  if (familyId == null) return null;
  final reporter = LocationReporter(ref.watch(positionSourceProvider), (fix) => ref.read(locationRepositoryProvider).report(familyId, fix));
  ref.onDispose(reporter.stop);
  return reporter;
});

final kidLocationReporterProvider = Provider<LocationReporter?>((ref) {
  final reporter = LocationReporter(ref.watch(positionSourceProvider), (fix) async => (await ref.read(childLocationApiProvider).report(fix)).sharing);
  ref.onDispose(reporter.stop);
  return reporter;
});
