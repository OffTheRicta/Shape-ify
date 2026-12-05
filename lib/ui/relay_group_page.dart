import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:qr/qr.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../astronomy/sky.dart';
import '../protocol/group_plan.dart';
import '../measurement/observation.dart';
import '../protocol/relay_client.dart';
import 'scroll_cues.dart';

enum GroupEntry { create, join }

class _ExperimentSettingsPage extends StatefulWidget {
  const _ExperimentSettingsPage({
    required this.name, required this.minimum, required this.target,
  });
  final String name;
  final int minimum;
  final int? target;

  @override
  State<_ExperimentSettingsPage> createState() => _ExperimentSettingsPageState();
}

class _ExperimentSettingsPageState extends State<_ExperimentSettingsPage> {
  bool commonPlane = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Experiment Settings')),
    body: SafeArea(child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Measurement Mode', style: Theme.of(context).textTheme.titleMedium),
        const Text('Applies to the whole group. Original readings are preserved.'),
        const SizedBox(height: 8),
        for (final option in [false, true])
          Card(child: ListTile(
            leading: Icon(commonPlane == option
              ? Icons.radio_button_checked : Icons.radio_button_unchecked),
            selected: commonPlane == option,
            title: Text(option ? 'Common-plane reference' : 'Gravity-referenced (default)'),
            subtitle: Text(option
              ? 'Compare fitted station directions against a shared plane.'
              : 'Use local gravity to define each station’s vertical direction.'),
            onTap: () => setState(() => commonPlane = option),
          )),
        const SizedBox(height: 12),
        const Card(child: ListTile(
          title: Text('Distance Mode'),
          subtitle: Text(GroupSettings.distanceLabel),
        )),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () => Navigator.pop(context, GroupSettings(
            name: widget.name, minimumObservers: widget.minimum,
            targetSize: widget.target, commonPlane: commonPlane,
          )),
          child: const Text('Next'),
        ),
      ],
    )),
  );
}

class _GroupInvitePage extends StatelessWidget {
  const _GroupInvitePage({required this.groupCode});

  final String groupCode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Group Created')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Icon(Icons.check_circle_outline, size: 44,
              color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Card(
              child: ListTile(
                title: const Text('Group Code'),
                subtitle: SelectableText(groupCode,
                  style: theme.textTheme.headlineMedium),
                trailing: IconButton(
                  tooltip: 'Copy code',
                  icon: const Icon(Icons.copy),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: groupCode));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Group code copied')),
                      );
                    }
                  },
                ),
              ),
            ),
            Builder(builder: (buttonContext) => OutlinedButton.icon(
              onPressed: () {
                final box = buttonContext.findRenderObject() as RenderBox;
                SharePlus.instance.share(ShareParams(
                  text: 'Open Shape-ify, choose Join Group, and enter $groupCode.',
                  subject: 'Shape-ify group invitation',
                  sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
                ));
              },
              icon: const Icon(Icons.share_outlined),
              label: const Text('Share Code'),
            )),
            OutlinedButton.icon(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text('Group Code · $groupCode'),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    SizedBox.square(dimension: 176, child: CustomPaint(
                      painter: _InviteQrPainter(groupCode),
                    )),
                    const SizedBox(height: 12),
                    const Text('Scan the code, then enter it in Join Group.'),
                  ]),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context),
                      child: const Text('Done')),
                  ],
                ),
              ),
              icon: const Icon(Icons.qr_code),
              label: const Text('QR Code'),
            ),
            const SizedBox(height: 12),
            const Text('Share this code with your observers to join.'),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
  }
}

class _InviteQrPainter extends CustomPainter {
  const _InviteQrPainter(this.code);

  final String code;

  @override
  void paint(Canvas canvas, Size size) {
    final image = QrImage(QrCode(1, QrErrorCorrectLevel.M)..addData(code));
    final module = size.shortestSide / (image.moduleCount + 8);
    final paint = Paint()..isAntiAlias = false;
    canvas.drawRect(Offset.zero & size, paint..color = Colors.white);
    paint.color = Colors.black;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var column = 0; column < image.moduleCount; column++) {
        if (image.isDark(row, column)) {
          canvas.drawRect(Rect.fromLTRB(
            ((column + 4) * module).roundToDouble(),
            ((row + 4) * module).roundToDouble(),
            ((column + 5) * module).roundToDouble(),
            ((row + 5) * module).roundToDouble(),
          ), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_InviteQrPainter oldDelegate) => oldDelegate.code != code;
}

class RelayGroupPage extends StatefulWidget {
  final double? latitude, longitude;
  final GroupEntry? entry;
  const RelayGroupPage({super.key, this.latitude, this.longitude, this.entry});
  @override
  State<RelayGroupPage> createState() => _RelayGroupPageState();
}

class _RelayGroupPageState extends State<RelayGroupPage> {
  final url = TextEditingController(
    text: const String.fromEnvironment(
      'SHAPEIFY_RELAY_URL',
      defaultValue: 'https://relay.roundhound.info',
    ),
  );
  final code = TextEditingController();
  final tag = TextEditingController();
  final groupName = TextEditingController();
  int minimumObservers = 3;
  int? targetSize;
  RelayIdentity? identity;
  Map<String, dynamic>? state;
  Timer? polling;
  String? error;
  bool busy = false;
  bool finding = false;
  bool refreshing = false;
  double? currentLatitude, currentLongitude;
  DistributedSkyPlan? search;
  Object? searchRevision;
  DateTime? searchStartedUtc;
  Map<String, bool> blockedCanSeeOtherStars = {};
  static const demo = bool.fromEnvironment('SHAPEIFY_DEMO');
  String _removedNotice(Object error) =>
      error.toString().contains('No geometrically shared star set')
      ? 'No suitable shared three-star set can be seen from your location '
            'and the group majority. Find a group with observers nearer to you.'
      : error.toString().contains('No window for the shared stars')
      ? 'There was no observing window for this group’s shared stars '
            'within 48 hours. Try another group or a later start time.'
      : 'You are no longer in this group. You can join another group '
            'or create your own.';

  @override
  void initState() {
    super.initState();
    currentLatitude = widget.latitude;
    currentLongitude = widget.longitude;
    code.addListener(() {
      if (mounted) setState(() {});
    });
    _restore();
    polling = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  Future<void> _restore() async {
    try {
      final saved = await RelayStore.read();
      if (saved != null && mounted) {
        setState(() {
          identity = saved;
          url.text = saved.url;
        });
        if (currentLatitude == null || currentLongitude == null) {
          await _updateReportedLocation();
        }
        await _refresh();
      }
    } catch (e) {
      _showError(e);
    }
  }

  void _showError(Object e) {
    if (mounted) {
      setState(() => error = e.toString().replaceFirst('Bad state: ', ''));
    }
  }

  Future<void> _perform(Future<Map<String, dynamic>> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await task();
      if (!mounted) return;
      final current = identity;
      if (current != null) await RelaySync.apply(current, result);
      if (mounted) {
        setState(() {
          state = result;
          search = null;
          blockedCanSeeOtherStars = {};
        });
      }
    } catch (e) {
      if (e.toString().contains('HTTP 410')) {
        await RelayStore.clear();
        if (mounted) {
          setState(() {
            identity = null;
            state = null;
            search = null;
            error = _removedNotice(e);
          });
        }
      } else {
        _showError(e);
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> _refresh() async {
    final current = identity;
    if (current == null || busy || finding || refreshing) return;
    refreshing = true;
    try {
      final client = RelayClient.forIdentity(current);
      var result = await client.status(current);
      final self = (result['members'] as List).cast<Map>().firstWhere(
        (m) => m['id'] == current.memberId,
      );
      if (result['phase'] == 'lobby' &&
          self['hasSite'] != true &&
          currentLatitude != null &&
          currentLongitude != null) {
        result = await client.site(
          current,
          currentLatitude!,
          currentLongitude!,
        );
      }
      final local = await RelaySync.apply(current, result);
      await RelaySync.pushPending(current, result, local);
      result = await client.status(current);
      if (mounted) {
        setState(() {
          state = result;
          if (currentLatitude != null && currentLongitude != null) {
            error = null;
          }
        });
      }
    } catch (e) {
      if (e.toString().contains('HTTP 410')) {
        await RelayStore.clear();
        if (mounted) {
          setState(() {
            identity = null;
            state = null;
            search = null;
            error = _removedNotice(e);
          });
        }
      } else {
        _showError(e);
      }
    } finally {
      refreshing = false;
    }
  }

  Future<void> _enter({required bool master}) async {
    if (busy) return;
    var settings = const GroupSettings();
    if (master && widget.entry == GroupEntry.create) {
      final chosen = await Navigator.of(context).push<GroupSettings>(
        MaterialPageRoute(builder: (_) => _ExperimentSettingsPage(
          name: groupName.text.trim(), minimum: minimumObservers, target: targetSize,
        )),
      );
      if (chosen == null || !mounted || busy) return;
      settings = chosen;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final joined = await RelayClient.enter(
        url.text,
        tag.text,
        code: master ? null : code.text.trim(),
        settings: settings,
      );
      if (!mounted) return;
      setState(() => identity = joined);
      if (master && joined.master) {
        unawaited(_openInvite(joined.code));
      }
      if (currentLatitude != null && currentLongitude != null) {
        await RelayClient.forIdentity(
          joined,
        ).site(joined, currentLatitude!, currentLongitude!);
      }
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) setState(() => busy = false);
      if (identity != null) {
        if (currentLatitude == null || currentLongitude == null) {
          await _updateReportedLocation();
        }
        await _refresh();
      }
    }
  }

  Future<void> _openInvite(String groupCode) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => _GroupInvitePage(groupCode: groupCode)),
      );

  Future<void> _reviewStation(RelayIdentity current, Map member) async {
    final readings = (state?['pendingObservations'] as List? ?? [])
        .whereType<Map>()
        .where((record) => record['observer'] == member['tag'])
        .map((record) => Observation.fromJson(Map<String, dynamic>.from(record)))
        .toList();
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Quality Review · ${member['tag']}'),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (readings.isEmpty) const Text('The relay reports three readings from this station.'),
            for (final reading in readings)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(reading.starId),
                subtitle: Text('${reading.altitudeDeg.toStringAsFixed(1)}° elevation · '
                  '${reading.azimuthDeg.toStringAsFixed(1)}° ${reading.azimuthReference} azimuth\n'
                  '±${reading.angularUncertaintyDeg.toStringAsFixed(1)}° recorded uncertainty'
                  '${reading.simulated ? ' · Simulated' : ''}'),
              ),
            if (readings.any((reading) => reading.azimuthReference == 'magnetic'))
              const Text('Magnetic headings carry compass uncertainty. The original headings are retained.'),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context),
            child: const Text('Back')),
          if (state?['reobservation'] == true && member['simulatedParticipant'] != true)
            OutlinedButton(
              onPressed: () => Navigator.pop(context, 'reobserve'),
              child: const Text('Request New Readings'),
            ),
          FilledButton(onPressed: () => Navigator.pop(context, 'ack'),
            child: const Text('Acknowledge readings')),
        ],
      ),
    );
    if (choice != null && mounted && identity?.memberId == current.memberId) {
      await _perform(() => RelayClient.forIdentity(current).action(
        current, choice, {'memberId': member['id']},
      ));
    }
  }

  Future<void> _updateReportedLocation() async {
    final current = identity;
    if (current == null || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final fix = await (() async {
        if (!await Geolocator.isLocationServiceEnabled()) {
          throw StateError('Turn on phone location services and try again.');
        }
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.denied ||
            permission == LocationPermission.deniedForever) {
          throw StateError(
            'Allow location while using the app to share your station.',
          );
        }
        return Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 25),
          ),
        );
      })().timeout(const Duration(seconds: 35));
      final result = await RelayClient.forIdentity(
        current,
      ).site(current, fix.latitude, fix.longitude);
      await RelaySync.apply(current, result);
      if (mounted) {
        setState(() {
          currentLatitude = fix.latitude;
          currentLongitude = fix.longitude;
          state = result;
          search = null;
        });
      }
    } on TimeoutException {
      _showError(
        StateError(
          'Location timed out. Try again when the phone has a clear GPS fix.',
        ),
      );
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> _find() async {
    if (finding || state == null) return;
    final sites = (state!['sites'] as List).cast<Map>();
    final revision = state!['revision'];
    setState(() {
      finding = true;
      error = null;
    });
    try {
      final request = GroupSkyRequest(
        [
          for (final s in sites)
            SkyLocation(
              (s['latitude'] as num).toDouble(),
              (s['longitude'] as num).toDouble(),
            ),
        ],
        DateTime.now().toUtc(),
        demo: demo,
      );
      final full = await compute(SkyGuide.planGroup, request);
      if (!mounted) return;
      if (full == null) {
        final compatible = await compute(
          SkyGuide.geometricallyCompatible,
          request,
        );
        if (!mounted) return;
        if (!compatible.first) {
          _showError(
            StateError(
              'Your location cannot share a usable '
              'three-star set with this group majority. Start a group with '
              'observers nearer to you.',
            ),
          );
          return;
        }
        final impossible = <int>[
          for (var i = 1; i < sites.length; i++)
            if (!compatible[i]) i,
        ];
        final current = identity!;
        final client = RelayClient.forIdentity(current);
        final latest = await client.status(current);
        if (latest['revision'] != revision) {
          if (mounted) {
            setState(() {
              state = latest;
              search = null;
              error = 'Group locations changed. Search again.';
            });
          }
          return;
        }
        if (impossible.isNotEmpty) {
          for (final index in impossible) {
            await client.remove(
              current,
              sites[index]['memberId'] as String,
              reason: 'no-shared-sky',
            );
          }
          final updated = await client.status(current);
          await RelaySync.apply(current, updated);
          if (mounted) {
            setState(() {
              state = updated;
              search = null;
              blockedCanSeeOtherStars = {};
              error =
                  '${impossible.map((i) => sites[i]['station']).join(', ')} '
                  'cannot ever share a usable three-star set with this group '
                  'majority and were removed. Their phones will explain how '
                  'to find a nearer group when they next connect. Search again '
                  'with the remaining members.';
            });
          }
          return;
        }
      }
      final found = full ?? await compute(SkyGuide.planWithBlocked, request);
      final current = identity!;
      final latest = await RelayClient.forIdentity(current).status(current);
      if (latest['revision'] != revision) {
        if (mounted) {
          setState(() {
            state = latest;
            search = null;
            error = 'Group locations changed. Search again.';
          });
        }
        return;
      }
      final otherStars = <String, bool>{};
      if (found != null) {
        for (var i = 0; i < sites.length; i++) {
          if (found.windows[i].isEmpty) {
            otherStars[sites[i]['memberId']
                as String] = SkyGuide.hasIndependentThreeSoon(
              request.sites[i],
              request.startUtc,
              demo: demo,
            );
          }
        }
      }
      if (mounted) {
        if (found == null) {
          _showError(
            StateError(
              'No shared catalogue stars give at least 60% '
              'of this group (minimum three people) a window in the next '
              '30 minutes. Try again when more observers have dark skies.',
            ),
          );
        } else {
          setState(() {
            search = found;
            searchRevision = revision;
            searchStartedUtc = request.startUtc;
            blockedCanSeeOtherStars = otherStars;
          });
        }
      }
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) setState(() => finding = false);
    }
  }

  Future<void> _sendPlan(DistributedSkyPlan chosen) async {
    if (!chosen.openingReady ||
        chosen.windows.any((windows) => windows.isEmpty)) {
      _showError(
        StateError(
          'A Go plan requires at least 60% within '
          '30 minutes and a later window for every remaining participant. '
          'Recheck the skies or remove those without a viable window.',
        ),
      );
      return;
    }
    final current = identity!;
    final sites = (state!['sites'] as List).cast<Map>();
    final now = DateTime.now().toUtc();
    if (searchStartedUtc == null ||
        now.difference(searchStartedUtc!) > const Duration(minutes: 5)) {
      setState(() {
        search = null;
        error =
            'The sky search is over five '
            'minutes old. Recheck the stars before sending the plan.';
      });
      return;
    }
    try {
      final latest = await RelayClient.forIdentity(current).status(current);
      if (latest['revision'] != searchRevision) {
        if (mounted) {
          setState(() {
            state = latest;
            search = null;
            error = 'Group locations changed. Search again.';
          });
        }
        return;
      }
    } catch (e) {
      _showError(e);
      return;
    }
    final windows = <String, List<Map<String, String>>>{};
    final reserved = <String>[];
    for (var i = 0; i < sites.length; i++) {
      final memberId = sites[i]['memberId'] as String;
      windows[memberId] = chosen.windows[i].map((w) => w.toJson()).toList();
      if (!chosen.windows[i].any(
        (w) => !now.isBefore(w.startUtc) && !now.isAfter(w.endUtc),
      )) {
        reserved.add(memberId);
      }
    }
    await _perform(
      () => RelayClient.forIdentity(current).action(current, 'plan', {
        'distributed': true,
        'stars': chosen.stars.map((star) => star.name).toList(),
        'targetUtc': now.add(const Duration(minutes: 1)).toIso8601String(),
        'windows': windows,
        'reservedMemberIds': reserved,
      }),
    );
    if (!mounted || error != null || state?['phase'] != 'observing') return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Plan Issued'),
        content: Text('Group ${current.code}\n\n'
          '${chosen.stars.map((star) => star.name).join(' · ')}\n\n'
          'Each observer can see their local window. '
          '${reserved.length} reserved for a later window.'),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(context),
            child: const Text('Continue')),
        ],
      ),
    );
  }

  Future<void> _removeMember(Map site, {bool noWindow = false}) async {
    final memberId = site['memberId'] as String;
    final station = site['station'] as String;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove $station?'),
        content: Text(
          noWindow
              ? '$station has no window for these shared stars within 48 hours. '
                    'Removing them ends their participation in this group.'
              : 'Removing $station ends their participation in this group. '
                    'The remaining members stay together.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep participant'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted || identity == null) return;
    final current = identity!;
    await _perform(
      () => RelayClient.forIdentity(
        current,
      ).remove(current, memberId, reason: noWindow ? 'no-window' : 'manual'),
    );
  }

  Future<void> _leaveGroup(
    RelayIdentity current,
    String phase,
    bool ownReadings,
  ) async {
    if (!current.master &&
        ['lobby', 'planning', 'observing'].contains(phase) &&
        !ownReadings) {
      if (busy) return;
      setState(() => busy = true);
      try {
        await RelayClient.forIdentity(
          current,
        ).remove(current, current.memberId);
      } catch (e) {
        _showError(e);
        return;
      } finally {
        if (mounted) setState(() => busy = false);
      }
    }
    await RelayStore.clear();
    if (mounted) {
      setState(() {
        identity = null;
        state = null;
        search = null;
        blockedCanSeeOtherStars = {};
      });
    }
  }

  Future<void> _openWebResults(String groupCode) async {
    final page = Uri.https('roundhound.info', '/shapeify/', {
      'group': groupCode,
      'view': 'flat',
    });
    try {
      if (await launchUrl(page, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The website link remains available for a later retry.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open web results. Visit $page')),
      );
    }
  }

  @override
  void dispose() {
    polling?.cancel();
    url.dispose();
    code.dispose();
    tag.dispose();
    groupName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = identity;
    final data = state;
    final members = (data?['members'] as List? ?? []).cast<Map>();
    final phase = data?['phase'] as String? ?? 'connecting';
    final received = (data?['pendingObservations'] as List? ?? []).length;
    final canReplan =
        phase == 'observing' &&
        received == 0 &&
        members.every((m) => (m['received'] as List).isEmpty);
    final plan = data?['plan'] as Map?;
    final groupSettings = GroupSettings.fromJson(data?['settings'] as Map?);
    final allReady = members.length >= groupSettings.minimumObservers &&
        members.every((m) => m['hasSite'] == true);
    final searchResult = search;

    final sitesData = (data?['sites'] as List? ?? []).cast<Map>();
    final blockedSites = searchResult == null
        ? <Map>[]
        : <Map>[
            for (var i = 0; i < sitesData.length; i++)
              if (i < searchResult.windows.length &&
                  searchResult.windows[i].isEmpty)
                sitesData[i],
          ];
    final ownSite = data?['self'] is Map
        ? (data!['self'] as Map)['site'] as Map?
        : null;
    final now = DateTime.now().toUtc();
    final ownWindows = (plan?['window'] as List? ?? const []).cast<Map>();
    final duringWindow =
        plan != null &&
        (plan['distributed'] == true
            ? ownWindows.any(
                (w) =>
                    !now.isBefore(DateTime.parse(w['startUtc'] as String)) &&
                    !now.isAfter(DateTime.parse(w['endUtc'] as String)),
              )
            : now
                      .difference(DateTime.parse(plan['targetUtc'] as String))
                      .inMinutes
                      .abs() <=
                  45);
    final siteAvailable = currentLatitude != null && currentLongitude != null;
    final darkEnough =
        demo ||
        siteAvailable &&
            SkyGuide.sunAltitude(currentLatitude!, currentLongitude!, now) < -6;
    final starsReady =
        siteAvailable &&
        plan != null &&
        (plan['stars'] as List).every((name) {
          final guideStar = SkyGuide.brightStars.where(
            (star) => star.name == name,
          );
          if (guideStar.isEmpty) return false;
          final altitude = SkyGuide.horizontal(
            guideStar.first,
            currentLatitude!,
            currentLongitude!,
            now,
          ).altitudeDeg;
          return altitude >= 12 && altitude <= 85;
        });
    final ownMembers = members.where(
      (member) => member['id'] == current?.memberId,
    );
    final allThreeReceived =
        ownMembers.isNotEmpty &&
        (ownMembers.first['received'] as List).length == 3;
    final cameraReady =
        phase == 'observing' &&
        duringWindow &&
        darkEnough &&
        starsReady &&
        !allThreeReceived &&
        !(plan['excludedStations'] as List).contains(current?.tag);
    final pendingAck = current != null && current.master && phase == 'observing'
        ? members
              .where(
                (m) =>
                    m['excluded'] != true &&
                    (m['received'] as List).length == 3 &&
                    m['acknowledged'] != true,
              )
              .toList()
        : <Map>[];
    final publishReady =
        current != null &&
        current.master &&
        phase == 'observing' &&
        plan?['distributed'] != true &&
        members.every(
          (m) =>
              m['excluded'] == true ||
              ((m['received'] as List).length == 3 &&
                  m['acknowledged'] == true),
        );
    final actionId = current == null
        ? 'create-group'
        : cameraReady
        ? 'camera'
        : phase == 'lobby' && current.master
        ? 'begin'
        : (phase == 'planning' || canReplan) && current.master
        ? (searchResult == null
              ? 'find'
              : blockedSites.isNotEmpty || !searchResult.openingReady
              ? 'resolve-plan'
              : 'send-plan')
        : pendingAck.isNotEmpty
        ? 'ack-${pendingAck.first['id']}'
        : publishReady
        ? 'publish'
        : data?['published'] != null
        ? 'results'
        : null;
    final activeMembers = members.where((member) => member['excluded'] != true).toList();
    final submitted = activeMembers.where((member) =>
      (member['received'] as List).length == 3).length;
    final title = current == null ? switch (widget.entry) {
      GroupEntry.create => 'Create Group',
      GroupEntry.join => 'Join Group',
      null => 'Group',
    } : switch (phase) {
      'lobby' => 'Group Lobby',
      'planning' => current.master ? 'Observation Plan' : 'Waiting for the Plan',
      'observing' => submitted == activeMembers.length && submitted > 0
        ? 'All Observations Received'
        : cameraReady ? 'My Star Plan' : 'Group Progress',
      _ => data?['published'] != null ? 'Group Results' : 'Group',
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: ActionFirstScroll(
          actionId: actionId,
          builder: (scrollController) => ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
            children: [
              if (current == null || phase == 'lobby' || phase == 'planning')
                Center(child: Image.asset('assets/shapeify-signature.png',
                  width: 180, excludeFromSemantics: true)),
              if (current == null) ...[
                Text(
                  switch (widget.entry) {
                    GroupEntry.create => 'Your group gets a five-letter invite code.',
                    GroupEntry.join => 'Enter the five-letter code from your organizer.',
                    null => 'Create a group or enter the five-letter code from your organizer.',
                  },
                ),
                if (!demo)
                  const Text(
                    'Real observations are retained for the public Shape-ify collection. Locations are used for calculations; the public display deliberately shifts station positions.',
                  ),
                if (widget.entry == GroupEntry.create) ...[
                  TextField(controller: groupName, maxLength: 50,
                    decoration: const InputDecoration(labelText: 'Group name (optional)')),
                  DropdownButtonFormField<int>(
                    initialValue: minimumObservers,
                    decoration: const InputDecoration(labelText: 'Minimum observers'),
                    items: [for (var n = 3; n <= 12; n++)
                      DropdownMenuItem(value: n, child: Text('$n'))],
                    onChanged: (value) => setState(() {
                      minimumObservers = value!;
                      if (targetSize != null && targetSize! < minimumObservers) targetSize = null;
                    }),
                  ),
                  DropdownButtonFormField<int>(
                    key: ValueKey(minimumObservers),
                    initialValue: targetSize ?? 0,
                    decoration: const InputDecoration(labelText: 'Target size (optional)'),
                    items: [
                      const DropdownMenuItem(value: 0, child: Text('No target')),
                      for (var n = minimumObservers; n <= 12; n++)
                        DropdownMenuItem(value: n, child: Text('$n')),
                    ],
                    onChanged: (value) => setState(() => targetSize = value == 0 ? null : value),
                  ),
                ],
                TextField(
                  controller: tag,
                  maxLength: 20,
                  decoration: const InputDecoration(
                    labelText: 'Your tag (optional)',
                  ),
                ),
                if (widget.entry != GroupEntry.create) TextField(
                  controller: code,
                  maxLength: 5,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Five-letter group code',
                  ),
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    if (widget.entry != GroupEntry.join) FilledButton(
                      onPressed: busy ? null : () => _enter(master: true),
                      child: Text(widget.entry == GroupEntry.create ? 'Next' : 'Create group'),
                    ),
                    if (widget.entry == GroupEntry.join) FilledButton(
                      onPressed: busy || code.text.trim().length != 5
                          ? null
                          : () => _enter(master: false),
                      child: const Text('Join group'),
                    ),
                    if (widget.entry == null) OutlinedButton(
                      onPressed: busy || code.text.trim().length != 5
                          ? null
                          : () => _enter(master: false),
                      child: const Text('Join group'),
                    ),
                  ],
                ),
                ExpansionTile(
                  title: const Text('Connection settings'),
                  children: [
                    TextField(
                      controller: url,
                      decoration: const InputDecoration(
                        labelText: 'Relay address',
                        hintText: 'https://relay.example.org',
                      ),
                      keyboardType: TextInputType.url,
                    ),
                  ],
                ),
              ] else ...[
                SelectableText(
                  groupSettings.name.isEmpty ? 'Group ${current.code}'
                    : '${groupSettings.name} · ${current.code}',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                Text(
                  'Your tag: ${current.tag} • ${current.master ? 'Organizer' : 'Participant'}',
                ),
                Text('Status: $phase'),
                Text('${groupSettings.measurementLabel} · ${GroupSettings.distanceLabel}'),
                if (phase == 'observing' && activeMembers.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('$submitted of ${activeMembers.length} submitted'),
                  LinearProgressIndicator(value: submitted / activeMembers.length),
                ],
                const SizedBox(height: 8),
                if (cameraReady)
                  FilledButton.icon(
                    onPressed: busy ? null : () => Navigator.pop(context, true),
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('Start star observations'),
                  )
                else if (phase == 'lobby' && current.master)
                  FilledButton(
                    onPressed: busy || !allReady
                        ? null
                        : () => _perform(
                            () => RelayClient.forIdentity(
                              current,
                            ).action(current, 'begin'),
                          ),
                    child: const Text('Begin and find shared stars'),
                  )
                else if ((phase == 'planning' || canReplan) &&
                    current.master) ...[
                  if (searchResult == null)
                    FilledButton(
                      onPressed: finding ? null : _find,
                      child: Text(
                        finding
                            ? 'Checking each participant’s sky…'
                            : 'Find stars and individual windows',
                      ),
                    )
                  else if (blockedSites.isNotEmpty ||
                      !searchResult.openingReady) ...[
                    if (!searchResult.openingReady)
                      Text(
                        'Not ready to go: fewer '
                        'than 60% of this group (minimum three) can use these stars '
                        'in the next 30 minutes.',
                      ),
                    if (searchResult.nextOpeningUtc != null)
                      Text(
                        'Possible group opening to recheck: '
                        '${searchResult.nextOpeningUtc!.toLocal()}',
                      ),
                    if (blockedSites.isNotEmpty)
                      Text(
                        '${blockedSites.length} participant(s) have no window '
                        'for these stars within 48 hours. You may remove them '
                        'and search again, or wait for a different star set.',
                      ),
                    for (final site in blockedSites)
                      FilledButton.icon(
                        onPressed: busy || finding
                            ? null
                            : () => _removeMember(site, noWindow: true),
                        icon: const Icon(Icons.person_remove_outlined),
                        label: Text('Remove ${site['station']} (no window)'),
                      ),
                    OutlinedButton(
                      onPressed: busy || finding ? null : _find,
                      child: const Text('Recheck sky windows'),
                    ),
                  ] else
                    FilledButton(
                      onPressed: busy ? null : () => _sendPlan(searchResult),
                      child: Text(
                        searchResult.reservedAt(now).isEmpty
                            ? 'Send three-star plan to everyone'
                            : 'Reserve later observers and send the plan',
                      ),
                    ),
                ] else if (pendingAck.isNotEmpty)
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => _reviewStation(current, pendingAck.first),
                    child: Text('Review ${pendingAck.first['tag']}'),
                  )
                else if (publishReady)
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => _perform(
                            () => RelayClient.forIdentity(
                              current,
                            ).action(current, 'publish'),
                          ),
                    child: const Text('Send completed results to everyone'),
                  )
                else if (data?['published'] != null)
                  FilledButton.icon(
                    onPressed: () => Navigator.pop(context, false),
                    icon: const Icon(Icons.insights_outlined),
                    label: const Text('View results'),
                  )
                else if (phase == 'lobby' && !current.master)
                  const Text('Waiting for the organizer to begin.'),
                if (data?['published'] != null)
                  OutlinedButton.icon(
                    onPressed: () => _openWebResults(current.code),
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('View results on website'),
                  ),
                if (!demo && current.master && data?['archive'] == 'pending')
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => _perform(
                            () => RelayClient.forIdentity(
                              current,
                            ).action(current, 'archive'),
                          ),
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: const Text('Retry website upload'),
                  ),
                const SizedBox(height: 12),
                if (ownSite != null)
                  Text(
                    'Your reported GPS: ${(ownSite['latitude'] as num).toStringAsFixed(3)}°, '
                    '${(ownSite['longitude'] as num).toStringAsFixed(3)}°',
                  ),
                if (['lobby', 'planning', 'observing'].contains(phase) &&
                    received == 0 &&
                    members.every((m) => (m['received'] as List).isEmpty))
                  TextButton.icon(
                    onPressed: busy ? null : _updateReportedLocation,
                    icon: const Icon(Icons.my_location_outlined),
                    label: const Text('Refresh this phone’s reported GPS'),
                  ),
                if (current.master && sitesData.isNotEmpty) ...[
                  const Text(
                    'Reported station locations (rounded to about 2 km):',
                  ),
                  for (final site in sitesData)
                    Text(
                      '${site['station']}: ${(site['latitude'] as num).toStringAsFixed(3)}°, '
                      '${(site['longitude'] as num).toStringAsFixed(3)}° · '
                      '${SkyGuide.sunAltitude((site['latitude'] as num).toDouble(), (site['longitude'] as num).toDouble(), now) < -8 ? 'dark now' : 'not dark now'}',
                    ),
                ],
                if (phase == 'observing' && plan != null) ...[
                  if (allThreeReceived)
                    const Text(
                      'All three readings received. Results update as the group submits.',
                    )
                  else if (!cameraReady)
                    const Text(
                      'Observations open during your scheduled sky window.',
                    ),
                ],
                if (phase == 'lobby') ...[
                  const Text(
                    'Share the five-letter code. Each participant sends an approximate location automatically.',
                  ),
                  if (current.master)
                    OutlinedButton.icon(
                      onPressed: () => _openInvite(current.code),
                      icon: const Icon(Icons.share_outlined),
                      label: const Text('Invite observers'),
                    ),
                  if (current.master)
                    Text(
                      '${members.length}/${groupSettings.targetSize ?? 12} joined • '
                      '${members.where((m) => m['hasSite'] == true).length} locations ready',
                    ),
                ],
                if ((phase == 'planning' || canReplan) && current.master) ...[
                  const Text(
                    'Check everyone now, then every five minutes. If no full-group opening is available in 30 minutes, try 90%, 80%, 70%, then 60% (at least three). Others keep later chances with the same stars.',
                  ),
                  if (searchResult != null) ...[
                    Text(
                      'Shared stars: ${searchResult.stars.map((s) => s.name).join(' • ')}',
                    ),
                    const Text(
                      'Named catalogue stars, visual magnitude +2.5 or brighter. Confirm them by eye before recording.',
                    ),
                    for (var i = 0; i < sitesData.length; i++) ...[
                      if (searchResult.windows[i].isEmpty) ...[
                        Text(
                          '${sitesData[i]['station']}: no window for these '
                          'shared stars within 48 hours.',
                        ),
                        Text(
                          blockedCanSeeOtherStars[sitesData[i]['memberId']] ==
                                  true
                              ? 'Other suitable stars are visible there soon.'
                              : 'No suitable three-star set there in the next 30 minutes.',
                        ),
                      ] else
                        Text(
                          '${sitesData[i]['station']}: '
                          '${searchResult.windows[i].first.startUtc.toLocal()} – '
                          '${searchResult.windows[i].first.endUtc.toLocal()}'
                          '${searchResult.windows[i].first.startUtc.difference(now) > const Duration(hours: 12) ? ' · later chance' : ''}',
                        ),
                    ],
                    if (searchResult.openingReady && blockedSites.isEmpty)
                      Text(
                        searchResult.reservedAt(now).isEmpty
                            ? 'Everyone has a usable window now.'
                            : '${searchResult.reservedAt(now).length} participant(s) are waiting for their scheduled windows.',
                      ),
                  ] else if (!finding && searchResult == null)
                    const Text(
                      'Find today’s group opening, then later chances for members who miss it.',
                    ),
                ],
                if (phase == 'planning' && !current.master)
                  const Text(
                    'Organizer is selecting the three shared stars. This screen will update automatically.',
                  ),
                if (plan != null) ...[
                  Text('Shared stars: ${(plan['stars'] as List).join(' • ')}'),
                  if (plan['distributed'] == true) ...[
                    Text(
                      'Submit within 48 hours: deadline ${DateTime.parse(plan['deadlineUtc'] as String).toLocal()}',
                    ),
                    for (final window in ownWindows)
                      Text(
                        'Your sky window: ${DateTime.parse(window['startUtc'] as String).toLocal()} – '
                        '${DateTime.parse(window['endUtc'] as String).toLocal()}',
                      ),
                    if (ownMembers.isNotEmpty &&
                        ownMembers.first['reserved'] == true)
                      const Text(
                        'Reserved • You are still in the group and your three measurements are required. Your observing window has not opened yet. Return in the window above. You will receive the interim result; you may also leave and start a new group.',
                      ),
                    if (ownMembers.isNotEmpty &&
                        ownMembers.first['reserved'] != true)
                      const Text(
                        'Some members are outside the current dark window. Their measurements will be added as they arrive. You and reserved members receive an interim result when three stations finish. Everyone receives the final result within 48 hours.',
                      ),
                  ] else
                    Text(
                      'Observation window: ${(DateTime.parse(plan['targetUtc'] as String)).toLocal()} (±45 minutes)',
                    ),
                  if ((plan['excludedStations'] as List).contains(current.tag))
                    const Text(
                      'Your location is outside this dark-sky window.',
                    ),
                ],
                if (phase == 'observing') ...[
                  if (current.master)
                    Text(
                      '$received readings received. Confirm each station after all three arrive.',
                    ),
                  if (current.master && plan?['distributed'] == true)
                    const Text(
                      'Results update as observations arrive. Later observers remain in the group until the 48-hour deadline.',
                    ),
                ],
                if (data?['published'] != null)
                  const Text(
                    'Group readings are on this phone. Open Results; the group will update as more participants submit.',
                  ),
                for (final member in members)
                  ListTile(
                    dense: true,
                    title: Text('${member['tag']}'),
                    titleTextStyle: member['reserved'] == true
                        ? TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurface.withValues(alpha: 0.45),
                          )
                        : null,
                    subtitle: Text(
                      member['hasSite'] == true
                          ? '${member['reserved'] == true ? 'Reserved · waiting for sky window · ' : ''}'
                                '${(member['received'] as List).length}/3 stars received${member['acknowledged'] == true ? ' • acknowledged' : ''}'
                          : 'Waiting for approximate location',
                    ),
                    trailing:
                        current.master &&
                            [
                              'lobby',
                              'planning',
                              'observing',
                            ].contains(phase) &&
                            (member['received'] as List).isEmpty &&
                            member['id'] != current.memberId
                        ? IconButton(
                            tooltip: 'Remove member',
                            icon: const Icon(Icons.person_remove_outlined),
                            onPressed: busy || finding
                                ? null
                                : () => _removeMember({
                                    'memberId': member['id'],
                                    'station': member['tag'],
                                  }),
                          )
                        : null,
                  ),
                TextButton(
                  onPressed: busy ? null : _refresh,
                  child: const Text('Refresh'),
                ),
                TextButton(
                  onPressed: busy || finding
                      ? null
                      : () => _leaveGroup(
                          current,
                          phase,
                          ownMembers.isNotEmpty &&
                              (ownMembers.first['received'] as List).isNotEmpty,
                        ),
                  child: Text(
                    current.master ||
                            (ownMembers.isNotEmpty &&
                                (ownMembers.first['received'] as List)
                                    .isNotEmpty)
                        ? 'Disconnect this phone from the group'
                        : 'Leave this group',
                  ),
                ),
              ],
              if (busy) const LinearProgressIndicator(),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
