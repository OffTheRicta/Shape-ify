import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'permission_notice.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:qr/qr.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../astronomy/sky.dart';
import '../protocol/group_plan.dart';
import '../measurement/observation.dart';
import '../protocol/relay_client.dart';

enum GroupEntry { create, join }

class _TelescopeIcon extends CustomPainter {
  final Color colour;
  const _TelescopeIcon(this.colour);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 22, size.height / 22);
    final paint = Paint()..color = colour..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(3, 12), const Offset(17, 5), paint..strokeWidth = 5);
    canvas.drawLine(const Offset(17, 2), const Offset(20, 8), paint..strokeWidth = 3);
    paint.strokeWidth = 2;
    canvas.drawLine(const Offset(10, 10), const Offset(10, 20), paint);
    canvas.drawLine(const Offset(10, 12), const Offset(5, 20), paint);
    canvas.drawLine(const Offset(10, 12), const Offset(15, 20), paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TelescopeIcon oldDelegate) => oldDelegate.colour != colour;
}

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
  String? locationError;
  late GroupEntry? entry;
  bool busy = false;
  bool reportingLocation = false;
  bool finding = false;
  bool refreshing = false;
  bool revisingPlan = false;
  bool? showProgress;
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
    entry = widget.entry;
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
    if (master) {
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
    if (current == null || busy || !mounted) return;
    setState(() {
      busy = true;
      reportingLocation = true;
      locationError = null;
    });
    try {
      final fix = await (() async {
        if (!await Geolocator.isLocationServiceEnabled()) {
          throw StateError('Turn on phone location services and try again.');
        }
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          if (!mounted || !await confirmAndroidPermission(context,
            title: 'Location for your group',
            explanation: 'Shape-ify uses your location to find visible stars '
                'and shares an approximate location with the group service. '
                'Published positions are shifted again on the public map.',
          )) {
            return null;
          }
          if (!mounted) return null;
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
      if (!mounted || fix == null) return;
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
      if (mounted) {
        setState(() => locationError =
            'Location timed out. Tap Retry Location to try again.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => locationError =
            e.toString().replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          reportingLocation = false;
        });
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
    setState(() => revisingPlan = false);
    final settings = GroupSettings.fromJson(state?['settings'] as Map?);
    final observe = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (context) => Scaffold(
        appBar: AppBar(title: const Text('Plan Issued')),
        body: SafeArea(child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Icon(Icons.send_rounded, size: 46),
            Text(current.code, textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Card(child: Column(children: [
              const ListTile(leading: Icon(Icons.check_circle_outline),
                title: Text('Observation plan sent')),
              ListTile(leading: const Icon(Icons.star_outline),
                title: Text(chosen.stars.map((star) => star.name).join(' · '))),
              ListTile(leading: const Icon(Icons.schedule),
                title: Text(reserved.isEmpty ? 'All observers have a window'
                  : '${reserved.length} reserved for later windows')),
              ListTile(leading: const Icon(Icons.sensors),
                title: Text(settings.measurementLabel)),
              const ListTile(leading: Icon(Icons.straighten),
                title: Text(GroupSettings.distanceLabel)),
            ])),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => Navigator.pop(context, true),
              child: const Text('Begin My Observations')),
          ],
        )),
      )),
    );
    if (observe == true && mounted) Navigator.pop(context, true);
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
    bool starsVisibleAt(double latitude, double longitude) =>
        plan != null &&
        (plan['stars'] as List).every((name) {
          final guideStar = SkyGuide.brightStars.where(
            (star) => star.name == name,
          );
          if (guideStar.isEmpty) return false;
          final altitude = SkyGuide.horizontal(
            guideStar.first,
            latitude,
            longitude,
            now,
          ).altitudeDeg;
          return altitude >= 12 && altitude <= 85;
        });
    final starsReady = siteAvailable &&
        starsVisibleAt(currentLatitude!, currentLongitude!);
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
        (plan?['distributed'] != true || data?['canFinalizeDistributed'] == true) &&
        members.where((m) => m['excluded'] != true).length >= 3 &&
        members.every(
          (m) =>
              m['excluded'] == true ||
              ((m['received'] as List).length == 3 &&
                  m['acknowledged'] == true),
        );
    final published = data?['published'] as Map?;
    final showPlanEditor = current?.master == true &&
        (phase == 'planning' || (canReplan && revisingPlan));
    final showParticipantPlan = plan != null &&
        ((showProgress == false && (!allThreeReceived || current?.master == true)) ||
          (showProgress == null && !allThreeReceived &&
            (cameraReady || current?.master == false)));
    final localizations = MaterialLocalizations.of(context);
    String formatLocal(DateTime utc) {
      final local = utc.toLocal();
      return '${localizations.formatShortDate(local)} · '
          '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
    }

    String formatWindow(DateTime start, DateTime end) =>
        '${formatLocal(start)} – ${formatLocal(end)}';

    Widget section(String title, List<Widget> contents) => Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
          child: Text(title, style: Theme.of(context).textTheme.titleSmall),
        ),
        ...contents,
      ]),
    );

    final siteByMember = {for (final site in sitesData) site['memberId']: site};
    Widget skyStatus(Map member) {
      final id = member['id'];
      final site = siteByMember[id];
      final latitude = (site?['latitude'] as num?)?.toDouble();
      final longitude = (site?['longitude'] as num?)?.toDouble();
      final located = latitude != null && longitude != null;
      final insideWindow = plan?['distributed'] == true
          ? ((plan?['windows'] as Map?)?[id] as List? ?? const []).any((raw) {
              final start = DateTime.tryParse(raw['startUtc'] as String? ?? '');
              final end = DateTime.tryParse(raw['endUtc'] as String? ?? '');
              return start != null && end != null &&
                  !now.isBefore(start) && !now.isAfter(end);
            })
          : duringWindow;
      final dark = located && insideWindow &&
          SkyGuide.sunAltitude(latitude, longitude, now) < -6;
      final visible = located && starsVisibleAt(latitude, longitude);
      Color colour(bool ready) => !located ? Colors.grey
          : ready ? Colors.greenAccent : Colors.redAccent;
      return ListTile(
        dense: true,
        title: Text('${member['tag']}'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Tooltip(
            message: !located ? 'Location unavailable'
                : dark ? 'In the dark window' : 'Outside the dark window',
            child: dark
                ? Icon(Icons.check_circle, color: colour(true), size: 22)
                : Text('☯', style: TextStyle(color: colour(false), fontSize: 24)),
          ),
          const SizedBox(width: 12),
          Tooltip(
            message: !located ? 'Star visibility unavailable'
                : visible ? 'All target stars in range' : 'Some target stars out of range',
            child: CustomPaint(size: const Size.square(22),
              painter: _TelescopeIcon(colour(visible))),
          ),
        ]),
      );
    }

    Widget memberRow(Map member, {required bool showReadings}) {
      final count = (member['received'] as List).length;
      final self = member['id'] == current?.memberId;
      final acknowledged = member['acknowledged'] == true;
      final ready = showReadings ? count == 3 : member['hasSite'] == true;
      final status = member['excluded'] == true ? 'Excluded'
          : !showReadings
            ? (self && reportingLocation ? 'Getting your location…'
                : self && locationError != null ? locationError!
                : ready ? 'Location ready' : 'Waiting for location')
          : acknowledged ? 'Acknowledged'
          : ready ? 'Submitted · awaiting review'
          : member['reserved'] == true ? 'Reserved · later window'
          : '$count / 3 readings received';
      final canRemove = current?.master == true && !self && count == 0 &&
          ['lobby', 'planning', 'observing'].contains(phase);
      return Card(child: ListTile(
        dense: true,
        leading: Icon(ready ? Icons.check_circle : Icons.radio_button_unchecked,
          color: ready ? const Color(0xff91dd56) : null),
        title: Text('${member['tag']}${self ? ' (you)' : ''}'),
        subtitle: Text(status),
        trailing: canRemove ? IconButton(
          tooltip: 'Remove member', icon: const Icon(Icons.person_remove_outlined),
          onPressed: busy || finding ? null : () => _removeMember({
            'memberId': member['id'], 'station': member['tag'],
          }),
        ) : null,
      ));
    }
    final activeMembers = members.where((member) => member['excluded'] != true).toList();
    final submitted = activeMembers.where((member) =>
      (member['received'] as List).length == 3).length;
    final needsReview = activeMembers.where((member) =>
      (member['received'] as List).length == 3 &&
      member['acknowledged'] != true).length;
    final title = current == null ? switch (entry) {
      GroupEntry.create => 'Create Group',
      GroupEntry.join => 'Join Group',
      null => 'Group',
    } : switch (phase) {
      'lobby' => 'Group Lobby',
      'planning' => current.master ? 'Observation Plan' : 'Waiting for the Plan',
      'observing' => showPlanEditor ? 'Observation Plan'
        : submitted == activeMembers.length && submitted > 0
          ? 'All Observations Received'
          : showParticipantPlan ? 'My Star Plan' : 'Group Progress',
      _ => data?['published'] != null ? 'Group Results' : 'Group',
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: ListView(
            key: ValueKey(title),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
            children: [
              if (current == null || phase == 'lobby' || phase == 'planning')
                Center(child: Image.asset('assets/shapeify-signature.png',
                  width: 180, excludeFromSemantics: true)),
              if (current == null && entry == null) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => setState(() => entry = GroupEntry.create),
                  icon: const Icon(Icons.group_add_outlined),
                  label: const Text('Create Group'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => setState(() => entry = GroupEntry.join),
                  icon: const Icon(Icons.groups_outlined),
                  label: const Text('Join Group'),
                ),
              ] else if (current == null) ...[
                Text(
                  switch (entry) {
                    GroupEntry.create => 'Your group gets a five-letter invite code.',
                    GroupEntry.join => 'Enter the five-letter code from your organizer.',
                    null => '',
                  },
                ),
                if (!demo)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Real observations join the public collection. '
                      'The public map shifts station locations.'),
                  ),
                if (entry == GroupEntry.create) ...[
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
                if (entry == GroupEntry.join) TextField(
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
                    if (entry == GroupEntry.create) FilledButton(
                      onPressed: busy ? null : () => _enter(master: true),
                      child: const Text('Next'),
                    ),
                    if (entry == GroupEntry.join) FilledButton(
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
                Text(current.code, textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge),
                if (groupSettings.name.isNotEmpty)
                  Text(groupSettings.name, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                if (phase == 'lobby') ...[
                  Text('${members.length}${groupSettings.targetSize == null ? '' : ' / ${groupSettings.targetSize}'} joined',
                    style: Theme.of(context).textTheme.titleMedium),
                  if (ownSite == null || locationError != null)
                    OutlinedButton.icon(
                      onPressed: busy ? null : _updateReportedLocation,
                      icon: const Icon(Icons.my_location_outlined),
                      label: Text(reportingLocation ? 'Getting Your Location…'
                          : locationError != null ? 'Retry Location' : 'Report My Location'),
                    ),
                  for (final member in members)
                    memberRow(member, showReadings: false),
                  if (groupSettings.targetSize case final int target)
                    for (var i = members.length; i < target; i++)
                      const ListTile(dense: true, leading: Icon(Icons.radio_button_unchecked),
                        title: Text('Waiting for observer…')),
                  if (current.master) ...[
                    OutlinedButton.icon(onPressed: () => _openInvite(current.code),
                      icon: const Icon(Icons.share_outlined), label: const Text('Invite Observers')),
                    if (!allReady)
                      Text('Planning opens once ${groupSettings.minimumObservers} observers join and everyone reports a location.'),
                    FilledButton(onPressed: busy || !allReady ? null : () => _perform(
                      () => RelayClient.forIdentity(current).action(current, 'begin')),
                      child: const Text('Plan Observation')),
                  ] else
                    const Text('Waiting for the organiser to begin.'),
                ] else if (showPlanEditor) ...[
                  if (searchResult == null) ...[
                    const Text('Find three shared stars and an observing window for each station.'),
                    FilledButton(onPressed: finding || busy ? null : _find,
                      child: Text(finding ? 'Checking skies…' : 'Find Shared Stars')),
                  ] else ...[
                    section('Suggested Stars', [
                      for (final star in searchResult.stars)
                        ListTile(dense: true, leading: const Icon(Icons.star_outline),
                          title: Text(star.name)),
                    ]),
                    section('Observation Windows', [
                      for (var i = 0; i < sitesData.length; i++)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.schedule),
                          title: Text('${sitesData[i]['station']}'),
                          subtitle: Text(searchResult.windows[i].isEmpty
                            ? (blockedCanSeeOtherStars[sitesData[i]['memberId']] == true
                              ? 'No window for these stars. Other stars may be visible.'
                              : 'No window for these stars within 48 hours.')
                            : formatWindow(searchResult.windows[i].first.startUtc,
                                searchResult.windows[i].first.endUtc)),
                        ),
                    ]),
                    if (!searchResult.openingReady)
                      const Text('Need at least 60% of observers, with a minimum of three, within 30 minutes.'),
                    if (searchResult.nextOpeningUtc case final DateTime next)
                      Text('Possible opening · ${formatLocal(next)}'),
                    for (final site in blockedSites)
                      OutlinedButton.icon(onPressed: busy || finding ? null
                        : () => _removeMember(site, noWindow: true),
                        icon: const Icon(Icons.person_remove_outlined),
                        label: Text('Remove ${site['station']} (no window)')),
                    if (searchResult.openingReady && blockedSites.isEmpty)
                      FilledButton(
                        onPressed: busy || finding ? null : () => _sendPlan(searchResult),
                        child: const Text('Confirm & Send Plan'),
                      )
                    else
                      FilledButton(onPressed: busy || finding ? null : _find,
                        child: const Text('Recheck Sky Windows')),
                  ],
                  if (phase == 'observing')
                    TextButton(onPressed: finding ? null : () => setState(() => revisingPlan = false),
                      child: const Text('Back to Group Progress')),
                ] else if (phase == 'planning') ...[
                  const Card(child: ListTile(leading: Icon(Icons.hourglass_top),
                    title: Text('Waiting for the Plan'),
                    subtitle: Text('Your organiser is choosing three shared stars.'))),
                ] else if (phase == 'observing' || published != null) ...[
                  if (showParticipantPlan) ...[
                    section('Target Stars', [
                      for (final name in (plan['stars'] as List))
                        ListTile(dense: true, leading: const Icon(Icons.star_outline),
                          title: Text('$name')),
                    ]),
                    if (current.master)
                      section('Participant Sky Status', [
                        for (final member in members) skyStatus(member),
                      ]),
                    section('Your Observation Window', [
                      if (plan['distributed'] == true)
                        for (final window in ownWindows)
                          ListTile(dense: true, title: Text(formatWindow(
                            DateTime.parse(window['startUtc'] as String),
                            DateTime.parse(window['endUtc'] as String)))),
                      if (plan['distributed'] != true)
                        ListTile(dense: true, title: Text(
                          '${formatLocal(DateTime.parse(plan['targetUtc'] as String))} (±45 min)')),
                    ]),
                    Text('${groupSettings.measurementLabel} · ${GroupSettings.distanceLabel}'),
                    if (!cameraReady)
                      Text((plan['excludedStations'] as List).contains(current.tag)
                        ? 'Your station is outside this plan.'
                        : 'Capture opens in your window when the three stars are visible.'),
                    FilledButton(
                      onPressed: busy || !cameraReady ? null : () => Navigator.pop(context, true),
                      child: const Text('Prepare to Observe'),
                    ),
                    TextButton(onPressed: () => setState(() => showProgress = true),
                      child: const Text('View Group Progress')),
                  ] else ...[
                    if (activeMembers.isNotEmpty) ...[
                      Text('$submitted / ${activeMembers.length} submitted',
                        style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(value: submitted / activeMembers.length),
                      const SizedBox(height: 8),
                    ],
                    if (submitted > 0 && submitted == activeMembers.length)
                      section('Observation Summary', [
                        ListTile(dense: true, title: const Text('Observations'),
                          trailing: Text('${submitted * 3}')),
                        ListTile(dense: true, title: const Text('Locations'),
                          trailing: Text('${activeMembers.where((m) => m['hasSite'] == true).length}')),
                        ListTile(dense: true, title: const Text('Quality review'),
                          subtitle: Text(needsReview == 0
                            ? 'All stations acknowledged'
                            : '$needsReview station(s) awaiting review')),
                      ]),
                    for (final member in members)
                      memberRow(member, showReadings: true),
                    if (pendingAck.isNotEmpty)
                      FilledButton(onPressed: busy ? null : () => _reviewStation(current, pendingAck.first),
                        child: const Text('Review Observation Quality'))
                    else if (publishReady)
                      FilledButton(onPressed: busy ? null : () => _perform(
                        () => RelayClient.forIdentity(current).action(current, 'publish')),
                        child: const Text('Process Results'))
                    else if (published != null)
                      FilledButton(onPressed: () => Navigator.pop(context, false),
                        child: Text(published['final'] == true ? 'View Results' : 'View Interim Results')),
                    if (allThreeReceived && published == null)
                      const Text('Relay received all three of your readings.'),
                    if (phase == 'observing' && (!allThreeReceived || current.master))
                      TextButton(onPressed: () => setState(() => showProgress = false),
                        child: const Text('My Star Plan')),
                    if (plan?['distributed'] == true && plan?['deadlineUtc'] is String &&
                        published?['final'] != true)
                      Text('Observation deadline · ${formatLocal(DateTime.parse(plan!['deadlineUtc'] as String))}'),
                    if (canReplan && current.master)
                      TextButton(onPressed: () => setState(() => revisingPlan = true),
                        child: const Text('Recheck Observation Plan')),
                  ],
                  if (published != null)
                    TextButton.icon(onPressed: () => _openWebResults(current.code),
                      icon: const Icon(Icons.open_in_new), label: const Text('View Results on Website')),
                  if (!demo && current.master && data?['archive'] == 'pending')
                    TextButton.icon(onPressed: busy ? null : () => _perform(
                      () => RelayClient.forIdentity(current).action(current, 'archive')),
                      icon: const Icon(Icons.cloud_upload_outlined),
                      label: const Text('Retry website upload')),
                ] else
                  const Text('Connecting to the group…'),
                if (['lobby', 'planning', 'observing'].contains(phase) &&
                    (phase != 'lobby' || (ownSite != null && locationError == null)) &&
                    members.every((member) => (member['received'] as List).isEmpty))
                  TextButton.icon(onPressed: busy ? null : _updateReportedLocation,
                    icon: const Icon(Icons.my_location_outlined),
                    label: Text(ownSite == null ? 'Report My Location' : 'Refresh My Location')),
                if (phase != 'lobby' && locationError != null)
                  Text(locationError!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),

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
    );
  }
}
