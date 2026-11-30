import 'package:dotted_line/dotted_line.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../theme/moovi_tokens.dart';
import '../place_search_controller.dart';
import '../places_service.dart';

const double _kFieldHeight = 46;
const double _kFieldGap = 16;

/// Carte de recherche (maquette 78) : champs « De » et « Destination » reliés
/// par un pointillé, épingle « choisir sur la carte » sur la destination,
/// destinations récentes (horloge, titre orange, adresse grise).
///
/// Le départ peut aussi être choisi sur la carte : appui long sur le champ
/// « De » → « Choisir sur la carte » dans le menu contextuel.
class RideSearchPanel extends StatefulWidget {
  const RideSearchPanel({
    super.key,
    required this.search,
    required this.onSuggestionTap,
    required this.onKnownPlaceTap,
    required this.onPickOnMap,
    required this.onClear,
    this.onUseMyLocation,
  });

  final PlaceSearchController search;
  final ValueChanged<PlaceSuggestion> onSuggestionTap;
  final ValueChanged<KnownPlace> onKnownPlaceTap;
  final ValueChanged<SearchField> onPickOnMap;
  final ValueChanged<SearchField> onClear;

  /// Remet « Ma position » comme départ (menu contextuel du champ « De »).
  final VoidCallback? onUseMyLocation;

  @override
  State<RideSearchPanel> createState() => _RideSearchPanelState();
}

class _RideSearchPanelState extends State<RideSearchPanel> {
  List<KnownPlace> _recents = const [];

  PlaceSearchController get _search => widget.search;

  @override
  void initState() {
    super.initState();
    // Une seule requête à l'ouverture de la recherche.
    PlacesService().recentDestinations().then(
      (v) {
        if (mounted) setState(() => _recents = v);
      },
      onError: (_) {},
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.25),
      borderRadius: BorderRadius.circular(MooviShape.radiusLarge),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 18, 12),
        child: ListenableBuilder(
          listenable: _search,
          builder: (_, __) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RouteFieldsLayout(
                origin: _field(SearchField.origin, 'De'),
                destination: _field(SearchField.destination, 'Destination'),
              ),
              Flexible(child: _buildBody()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(SearchField field, String hint) {
    final text = _search.textFor(field);
    final isDestination = field == SearchField.destination;

    return SoftField(
      trailing: [
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: text,
          builder: (_, value, __) => value.text.isEmpty
              ? const SizedBox.shrink()
              : GestureDetector(
                  onTap: () => widget.onClear(field),
                  behavior: HitTestBehavior.opaque,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(Icons.close_rounded,
                        color: Colors.white, size: 18),
                  ),
                ),
        ),
        if (isDestination)
          PickOnMapButton(
              onTap: () => widget.onPickOnMap(SearchField.destination)),
      ],
      child: TextField(
        controller: text,
        focusNode: _search.focusFor(field),
        onChanged: (t) => _search.onQueryChanged(field, t),
        textInputAction: TextInputAction.search,
        cursorColor: Colors.white,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14.5,
          fontWeight: FontWeight.w500,
        ),
        // Appui long sur « De » : choisir le départ sur la carte.
        contextMenuBuilder: isDestination
            ? null
            : (ctx, state) => AdaptiveTextSelectionToolbar.buttonItems(
                  anchors: state.contextMenuAnchors,
                  buttonItems: [
                    ...state.contextMenuButtonItems,
                    ContextMenuButtonItem(
                      label: 'Choisir sur la carte',
                      onPressed: () {
                        state.hideToolbar();
                        widget.onPickOnMap(SearchField.origin);
                      },
                    ),
                    if (widget.onUseMyLocation != null)
                      ContextMenuButtonItem(
                        label: 'Ma position',
                        onPressed: () {
                          state.hideToolbar();
                          widget.onUseMyLocation!();
                        },
                      ),
                  ],
                ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            color: Colors.white.withValues(alpha: 0.95),
            fontSize: 14.5,
          ),
          isDense: true,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_search.error != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
        child: Text(_search.error!,
            style: const TextStyle(color: MooviColors2.danger, fontSize: 13)),
      );
    }

    final suggestions = _search.suggestions;
    if (suggestions.isNotEmpty) {
      return ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.only(top: 12),
        itemCount: suggestions.length,
        itemBuilder: (_, i) {
          final s = suggestions[i];
          return _PlaceRow(
            icon: Icons.location_on_outlined,
            title: s.mainText,
            subtitle: s.secondaryText,
            onTap: () => widget.onSuggestionTap(s),
          );
        },
      );
    }

    if (_search.isLoading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: SizedBox(
            height: 20,
            width: 20,
            child: CircularProgressIndicator(
                strokeWidth: 2, color: MooviColors2.soft),
          ),
        ),
      );
    }

    if (_recents.isEmpty) return const SizedBox(height: 6);

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(top: 12),
      children: [
        for (final p in _recents)
          _PlaceRow(
            icon: Icons.schedule_rounded,
            title: p.label,
            subtitle: p.address == p.label ? '' : p.address,
            onTap: () => widget.onKnownPlaceTap(p),
          ),
      ],
    );
  }
}

/// Carte « De / Destination » en lecture seule, en haut des écrans d'offre
/// et de propositions (maquettes 79 et 80). [onTap] : modifier le trajet ;
/// [onPickDestination] : épingle, choisir la destination sur la carte.
class RideRouteCard extends StatelessWidget {
  const RideRouteCard({
    super.key,
    required this.from,
    required this.to,
    this.onTap,
    this.onPickDestination,
  });

  final String from;
  final String to;
  final VoidCallback? onTap;
  final VoidCallback? onPickDestination;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: 0.2),
      borderRadius: BorderRadius.circular(MooviShape.radiusLarge),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MooviShape.radiusLarge),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 18, 16),
          child: RouteFieldsLayout(
            origin: SoftField(child: _text(from, 'De')),
            destination: SoftField(
              trailing: [
                if (onPickDestination != null)
                  PickOnMapButton(onTap: onPickDestination!),
              ],
              child: _text(to, 'Destination'),
            ),
          ),
        ),
      ),
    );
  }

  Widget _text(String value, String hint) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Text(
          value.isEmpty ? hint : value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
}

/// Deux champs empilés reliés à gauche par un point noir cerclé d'orange, un
/// pointillé et une épingle (maquettes 78 à 80).
class RouteFieldsLayout extends StatelessWidget {
  const RouteFieldsLayout({
    super.key,
    required this.origin,
    required this.destination,
  });

  final Widget origin;
  final Widget destination;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 20,
          height: _kFieldHeight * 2 + _kFieldGap,
          child: Column(
            children: [
              SizedBox(
                height: _kFieldHeight,
                child: Center(
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      color: MooviColors2.ink,
                      shape: BoxShape.circle,
                      border: Border.all(color: MooviColors2.soft, width: 3),
                    ),
                  ),
                ),
              ),
              const Expanded(
                child: DottedLine(
                  direction: Axis.vertical,
                  lineThickness: 1.4,
                  dashLength: 3,
                  dashGapLength: 3,
                  dashColor: Color(0xFFBDBDBD),
                ),
              ),
              const SizedBox(
                height: _kFieldHeight,
                child: Center(
                  child: Icon(Icons.location_on_rounded,
                      size: 22, color: MooviColors2.action),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            children: [
              origin,
              const SizedBox(height: _kFieldGap),
              destination,
            ],
          ),
        ),
      ],
    );
  }
}

/// Champ orange doux (#ED7849) aux coins arrondis, texte blanc.
class SoftField extends StatelessWidget {
  const SoftField({super.key, required this.child, this.trailing = const []});

  final Widget child;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: _kFieldHeight,
      decoration: BoxDecoration(
        color: MooviColors2.soft,
        borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
        boxShadow: [
          BoxShadow(
            color: MooviColors2.soft.withValues(alpha: 0.3),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(child: Align(alignment: Alignment.centerLeft, child: child)),
          ...trailing,
        ],
      ),
    );
  }
}

/// Carré « choisir sur la carte » à droite du champ Destination.
class PickOnMapButton extends StatelessWidget {
  const PickOnMapButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(5),
      child: Tooltip(
        message: 'Choisir sur la carte',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: Ink(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Color.lerp(MooviColors2.soft, MooviColors2.brown, 0.12),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
            ),
            child: const Icon(Icons.location_on_rounded,
                color: Colors.white, size: 20),
          ),
        ),
      ),
    );
  }
}

class _PlaceRow extends StatelessWidget {
  const _PlaceRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
        child: Row(
          children: [
            Icon(icon, size: 26, color: MooviColors2.ink),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      color: MooviColors2.soft,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13.5, color: MooviColors2.textGrey),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
