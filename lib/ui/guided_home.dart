import 'dart:async';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException, SystemSound, SystemSoundType;
import 'package:geolocator/geolocator.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:url_launcher/url_launcher.dart';
import '../astronomy/sky.dart';
import '../measurement/device_orientation.dart';
import '../measurement/observation.dart';
import '../protocol/session.dart';
import '../protocol/session_repository.dart';
import '../protocol/relay_client.dart';
import 'home.dart';
import 'permission_notice.dart';
import 'relay_group_page.dart';
import 'welcome_home.dart';

class GuidedHome extends StatefulWidget {
  const GuidedHome({super.key});
  @override State<GuidedHome> createState() => _GuidedHomeState();
}

class _GuidedHomeState extends State<GuidedHome> with WidgetsBindingObserver {
  static const demo = bool.fromEnvironment('SHAPEIFY_DEMO');
  static const _privacyNoticeKey = 'privacyNoticeSeenV1';
  Position? position;
  ExperimentSession? session;
  String observer = '';
  RelayIdentity? relay;
  String? error;
  bool loading = true, locating = false, aiming = false, completed = false;
  bool captureInProgress = false;
  bool submitting = false;
  bool syncing = false;
  bool checkingDevice = false;
  bool? rearCameraAvailable, motionAvailable;
  Set<String> receivedStars = {};
  Set<String> heldReadings = {};
  Set<String> supersededReadings = {};
  int starIndex = 0;
  List<SkyTarget> stars = [];
  DateTime guideTime = DateTime.now().toUtc();
  CameraController? camera;
  StreamSubscription<AccelerometerEvent>? accelerometerSubscription;
  StreamSubscription<MagnetometerEvent>? magnetometerSubscription;
  Timer? refreshTimer, relayTimer;
  Axis3? gravity, magnetic;
  DeviceDirection? direction;
  DeviceDirection? steadyAnchor;
  DateTime? steadySince;
  bool stable = false;

  @override void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      session = await SessionRepository.active();
      relay = await RelayStore.read();
      observer = prefs.getString('stationName') ?? 'Station ${const Uuid().v4().substring(0, 6)}';
      if (relay != null) observer = relay!.tag;
      await prefs.setString('stationName', observer);
      if (!mounted) return;
      setState(() => loading = false);
      if (prefs.getBool(_privacyNoticeKey) != true) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (!mounted) return;
        await _showPrivacyNotice(firstRun: true);
        if (!mounted) return;
        await prefs.setBool(_privacyNoticeKey, true);
      }
      if (relay != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_openSessions());
        });
      }
    } catch (e) {
      if (mounted) setState(() { error = 'Could not open local session: $e'; loading = false; });
    }
  }

  Future<void> _locate() async {
    if (locating) return;
    setState(() { locating = true; error = null; });
    try {
      final fix = await (() async {
        if (!await Geolocator.isLocationServiceEnabled()) {
          throw StateError('Turn on phone location services and try again.');
        }
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          if (!mounted || !await confirmAndroidPermission(context,
            title: 'Location for observations',
            explanation: 'Shape-ify uses your location to find visible stars. '
                'For group observations, it shares an approximate location '
                'with the group service and shifts it again for the public map.',
          )) {
            return null;
          }
          if (!mounted) return null;
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.denied ||
            permission == LocationPermission.deniedForever) {
          throw StateError('Allow location while using the app to pick stars.');
        }
        return Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 25),
            ));
      })().timeout(const Duration(seconds: 35));
      if (!mounted || fix == null) return;
      position = fix;
      _updateTargets();
      refreshTimer?.cancel();
      refreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted && !aiming && !completed) setState(_updateTargets);
      });
      relayTimer?.cancel();
      relayTimer = Timer.periodic(const Duration(seconds: 12), (timer) {
        if (!mounted) { timer.cancel(); return; }
        if (!aiming) _syncRelay();
      });
      _syncRelay();
      setState(() {});
    } on TimeoutException {
      if (mounted) {
        setState(() => error =
            'Location is taking too long. You can create or join a group now, '
            'then retry location when the phone is ready.');
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => locating = false);
    }
  }

  void _updateTargets() {
    final fix = position;
    if (fix == null) return;
    final plan = session?.plan;
    if (plan == null) { stars = []; return; }
    guideTime = DateTime.now().toUtc();
    stars = [for (final name in plan.stars)
      SkyGuide.horizontal(
        SkyGuide.brightStars.firstWhere((star) => star.name == name),
        fix.latitude, fix.longitude, guideTime)];
  }

  Future<void> _syncRelay() async {
    final current = relay;
    if (current == null || syncing) return;
    syncing = true;
    try {
      final client = RelayClient.forIdentity(current);
      var status = await client.status(current);
      final updated = await RelaySync.apply(current, status);
      await RelaySync.pushPending(current, status, updated);
      status = await client.status(current);
      final synced = await RelaySync.apply(current, status);
      final superseded = await RelaySync.supersededReadings(current);
      final self = (status['members'] as List).cast<Map>()
          .firstWhere((member) => member['id'] == current.memberId);
      if (!mounted || aiming || relay?.memberId != current.memberId) return;
      setState(() {
        session = synced;
        supersededReadings = superseded;
        completed = _myReadings.length == 3;
        receivedStars = (self['received'] as List).cast<String>().toSet();
        _updateTargets();
      });
    } catch (_) { // Retain the local readings; retry when the relay is reachable.
    } finally {
      syncing = false;
    }
  }

  List<Observation> get _myReadings {
    final local = session;
    if (local == null) return [];
    return [
      for (final star in local.plan?.stars ?? const <String>[])
        ...local.observations.where((o) => o.observer == observer &&
          o.starId == star && !supersededReadings.contains(o.id)).take(1),
    ];
  }

  Future<void> _saveReading(Observation reading) async {
    final current = relay;
    if (current != null) {
      await RelaySync.holdForReview(current, reading.id);
      heldReadings.add(reading.id);
    }
    final updated = session!.withObservation(reading);
    await SessionRepository.save(updated);
    session = updated;
  }

  Future<void> _submitReadings() async {
    final current = relay;
    final readings = _myReadings;
    if (current == null || readings.length != 3 || submitting) return;
    setState(() => submitting = true);
    try {
      final ids = readings.map((o) => o.id).toList();
      await RelaySync.approveForSubmission(current, ids);
      if (!mounted) return;
      setState(() => heldReadings.removeAll(ids));
      await _syncRelay();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  Widget _reviewReadings() {
    final readings = _myReadings;
    final awaitingReview = readings.any((o) => heldReadings.contains(o.id));
    final received = readings.length == 3 &&
        readings.every((o) => receivedStars.contains(o.starId));
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(received ? 'Observations Submitted' : 'My Observation Complete',
          style: Theme.of(context).textTheme.headlineSmall),
        Text(received ? 'Relay received all three readings.'
          : awaitingReview ? 'Review your readings before submitting.'
          : 'Saved on this phone. Waiting for the relay to confirm receipt.'),
        for (final reading in readings)
          Card(child: ListTile(
            title: Text(reading.starId),
            subtitle: Text('${reading.altitudeDeg.toStringAsFixed(1)}° elevation · '
              '${reading.azimuthDeg.toStringAsFixed(1)}° ${reading.azimuthReference} azimuth\n'
              '${reading.observedUtc.toIso8601String()} · '
              '±${reading.angularUncertaintyDeg.toStringAsFixed(1)}° recorded uncertainty'),
          )),
        if (!received)
          FilledButton(
            onPressed: submitting || readings.length != 3 ? null : _submitReadings,
            child: Text(awaitingReview ? 'Submit My Observations' : 'Retry submission'),
          ),
        if (!awaitingReview)
          OutlinedButton(
            onPressed: _openSessions,
            child: const Text('View Group Progress'),
          ),
        if (received)
          OutlinedButton(onPressed: _openRecords, child: const Text('View Results')),
      ],
    );
  }

  bool get plannedWindowOpen {
    final plan = session?.plan;
    if (plan == null) { return false; }
    final now = DateTime.now().toUtc();
    if (plan.distributed) {
      return plan.windows.any((window) =>
        !now.isBefore(window.startUtc) && !now.isAfter(window.endUtc));
    }
    return now.difference(plan.targetUtc).inMinutes.abs() <= 45;
  }

  bool get includedInPlan => session?.plan != null &&
      !session!.plan!.excludedStations.contains(observer);

  bool get darkNow => demo || position != null &&
      SkyGuide.sunAltitude(position!.latitude, position!.longitude,
          DateTime.now().toUtc()) < -6;

  bool get sharedStarsVisibleNow {
    final fix = position;
    if (fix == null || stars.length != 3) return false;
    final now = DateTime.now().toUtc();
    return stars.every((target) {
      final altitude = SkyGuide.horizontal(target.star,
          fix.latitude, fix.longitude, now).altitudeDeg;
      return altitude >= 12 && altitude <= 85;
    });
  }

  Future<void> _checkDevice() async {
    if (checkingDevice) return;
    setState(() => checkingDevice = true);
    Future<bool> probe(Future<bool> check) async {
      try {
        return await check.timeout(const Duration(seconds: 6));
      } catch (_) {
        return false;
      }
    }
    final capabilities = await Future.wait([
      probe(availableCameras().then((cameras) =>
        cameras.any((camera) => camera.lensDirection == CameraLensDirection.back))),
      probe(Future.wait<bool>([
        accelerometerEventStream().timeout(const Duration(seconds: 5)).first.then((_) => true),
        magnetometerEventStream().timeout(const Duration(seconds: 5)).first.then((_) => true),
      ]).then((_) => true)),
    ]);
    if (!mounted) return;
    setState(() {
      rearCameraAvailable = capabilities[0];
      motionAvailable = capabilities[1];
      checkingDevice = false;
    });
  }

  Future<void> _start() async {
    if (!includedInPlan || !plannedWindowOpen ||
        !darkNow || !sharedStarsVisibleNow) { return; }
    final recorded = _myReadings.map((reading) => reading.starId).toSet();
    final next = stars.indexWhere((target) => !recorded.contains(target.star.name));
    if (next < 0) {
      if (mounted) setState(() => completed = true);
      return;
    }
    setState(() {
      loading = true;
      error = null;
      starIndex = next;
      completed = false;
    });
    if (demo) {
      await _demoCapture();
      return;
    }
    try {
      if (!await confirmAndroidPermission(context,
        title: 'Camera and motion for star observations',
        explanation: 'The camera shows a live view while you aim at a star. '
            'Motion sensors measure where the phone is pointing. Shape-ify '
            'saves the angles and time of your confirmed reading. '
            'It takes and saves no photos.',
      ) || !mounted) {
        return;
      }
      final cameras = await availableCameras();
      final backs = cameras.where((c) => c.lensDirection == CameraLensDirection.back);
      if (backs.isEmpty) throw StateError('No rear camera found');
      final controller = CameraController(backs.first, ResolutionPreset.medium,
          enableAudio: false);
      try {
        await controller.initialize();
      } catch (_) {
        await controller.dispose();
        rethrow;
      }
      if (!mounted) { await controller.dispose(); return; }
      camera = controller;
      accelerometerSubscription = accelerometerEventStream().listen((event) {
        gravity = Axis3(event.x, event.y, event.z);
        _updateDirection();
      });
      magnetometerSubscription = magnetometerEventStream().listen((event) {
        magnetic = Axis3(event.x, event.y, event.z);
        _updateDirection();
      });
      setState(() { aiming = true; loading = false; });
    } on CameraException catch (e) {
      final accessDenied = const {
        'CameraAccessDenied',
        'CameraAccessDeniedWithoutPrompt',
        'CameraAccessRestricted',
      }.contains(e.code);
      if (mounted) {
        setState(() {
          loading = false;
          error = accessDenied
              ? 'The observation guide needs camera access to show the sky while you aim.'
              : 'Camera could not start: ${e.description ?? e.code}';
        });
      }
    } catch (e) {
      if (mounted) setState(() { loading = false; error = 'Camera could not start: $e'; });
    } finally {
      if (mounted && loading) setState(() => loading = false);
    }
  }

  Future<void> _demoCapture() async {
    final fix = position;
    if (fix == null || session == null) return;
    setState(() { aiming = true; loading = false; });
    for (var i = starIndex; i < stars.length; i++) {
      if (!mounted) return;
      setState(() => starIndex = i);
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted || !aiming) return;
      final now = DateTime.now().toUtc();
      final target = SkyGuide.horizontal(stars[i].star, fix.latitude,
        fix.longitude, now);
      final coarse = relay == null ? null : CoarseLocation.from(fix.latitude, fix.longitude);
      final reading = Observation(id: const Uuid().v4(), observer: observer,
        starId: stars[i].star.name, method: 'SIMULATED demo reading; no photo or sensor input',
        notes: 'Simulated pointing. Not a naked-eye observation.',
        observedUtc: now, latitude: coarse?['latitude'] ?? fix.latitude,
        longitude: coarse?['longitude'] ?? fix.longitude,
        elevationM: 0, instrumentHeightM: 1.5,
        altitudeDeg: target.altitudeDeg, azimuthDeg: target.azimuthDeg,
        angularUncertaintyDeg: 15, positionUncertaintyM: 2000,
        nakedEyeConfirmed: false, simulated: true, azimuthReference: 'true');
      await _saveReading(reading);
    }
    if (mounted) setState(() { aiming = false; completed = true; });
  }

  void _updateDirection() {
    final reading = DeviceOrientation.rearCamera(gravity, magnetic);
    if (reading == null || !mounted || !aiming) return;
    final now = DateTime.now();
    final anchor = steadyAnchor;
    if (anchor == null ||
        (anchor.altitudeDeg - reading.altitudeDeg).abs() > .8 ||
        SkyGuide.angularDelta(anchor.magneticAzimuthDeg,
          reading.magneticAzimuthDeg).abs() > .8) {
      steadyAnchor = reading;
      steadySince = now;
    }
    setState(() {
      direction = reading;
      stable = now.difference(steadySince!) >= const Duration(milliseconds: 700);
    });
  }

  Future<void> _stopCamera() async {
    steadyAnchor = null;
    steadySince = null;
    stable = false;
    await accelerometerSubscription?.cancel();
    await magnetometerSubscription?.cancel();
    accelerometerSubscription = null;
    magnetometerSubscription = null;
    final old = camera;
    camera = null;
    if (old != null) await old.dispose();
    direction = null;
    gravity = null;
    magnetic = null;
  }

  @override void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive && camera != null) {
      _stopCamera();
      if (mounted) setState(() { aiming = false; error = 'Camera paused. Tap Start again.'; });
    }
  }

  Future<void> _capture() async {
    if (captureInProgress) return;
    setState(() => captureInProgress = true);
    final acknowledgement = Future<void>.delayed(const Duration(seconds: 1));
    unawaited(_playCaptureSound());
    try {
      await _recordCurrentStar();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save this reading: $e')));
      }
    } finally {
      await acknowledgement;
      if (mounted) setState(() => captureInProgress = false);
    }
  }

  Future<void> _playCaptureSound() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        await const MethodChannel('shapeify/capture_feedback')
            .invokeMethod<void>('shutter');
      } else {
        await SystemSound.play(SystemSoundType.click);
      }
    } on PlatformException {
      // Audio feedback should never affect the reading.
    } on MissingPluginException {
      // The platform may not provide a shutter sound.
    }
  }

  Future<void> _recordCurrentStar() async {
    final reading = direction;
    final fix = position;
    if (reading == null || fix == null) return;
    final target = SkyGuide.horizontal(stars[starIndex].star,
        fix.latitude, fix.longitude, DateTime.now().toUtc());
    if (!includedInPlan) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Your station is excluded from this shared sky plan. Ask the organizer for a later plan.')));
      }
      return;
    }
    if (!plannedWindowOpen) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Outside the shared observation time. Ask for a new plan.')));
      }
      return;
    }
    if (target.altitudeDeg < 12 || target.altitudeDeg > 85) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('This shared star is not at a usable height here now. Try later.')));
      }
      return;
    }
    if (reading.altitudeDeg <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Point the rear camera above the horizon.')));
      return;
    }
    final azGap = SkyGuide.angularDelta(target.azimuthDeg,
        reading.magneticAzimuthDeg).abs();
    final altGap = (target.altitudeDeg - reading.altitudeDeg).abs();
    if (azGap > 35 || altGap > 35) {
      final proceed = await showDialog<bool>(context: context, builder: (context) =>
          AlertDialog(title: const Text('Guide and phone disagree'),
              content: const Text('Check the star name and nearby magnetic interference. Record only if you can see the named star with your own eyes at the center of the camera frame.'),
              actions: [TextButton(onPressed: () => Navigator.pop(context, false),
                  child: const Text('Keep aiming')),
                FilledButton(onPressed: () => Navigator.pop(context, true),
                    child: const Text('I can see it'))]));
      if (proceed != true || !mounted) return;
    }
    final observed = DateTime.now().toUtc();
    // The raw magnetic heading is intentionally retained. A catalog-predicted
    // position must never be substituted for this observation.
    final coarse = relay == null ? null : CoarseLocation.from(fix.latitude, fix.longitude);
    final observation = Observation(
        id: const Uuid().v4(), observer: observer,
        starId: target.star.name, method: 'Rear camera orientation: gravity and magnetic field; uncalibrated magnetic north',
        notes: 'Guide offset: azimuth ${azGap.toStringAsFixed(0)}°, elevation ${altGap.toStringAsFixed(0)}°. Human confirmed naked-eye sighting.',
        observedUtc: observed, latitude: coarse?['latitude'] ?? fix.latitude,
        longitude: coarse?['longitude'] ?? fix.longitude,
        elevationM: relay != null ? 0 : (fix.altitude.isFinite ? fix.altitude.clamp(-12000.0, 100000.0).toDouble() : 0.0),
        instrumentHeightM: 1.5,
        altitudeDeg: reading.altitudeDeg,
        azimuthDeg: reading.magneticAzimuthDeg,
        angularUncertaintyDeg: 15,
        positionUncertaintyM: relay != null ? math.max(2000.0, fix.accuracy.isFinite ? fix.accuracy : 2000.0) :
          math.max(5.0, fix.accuracy.isFinite ? fix.accuracy : 20.0),
        nakedEyeConfirmed: true,
        azimuthReference: 'magnetic');
    final problems = observation.validate();
    if (problems.isNotEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problems.join('; '))));
      return;
    }
    await _saveReading(observation);
    if (!mounted) return;
    final measured = _myReadings.map((reading) => reading.starId).toSet();
    final next = stars.indexWhere((star) => !measured.contains(star.star.name));
    if (next >= 0) {
      setState(() => starIndex = next);
    } else {
      await _stopCamera();
      if (mounted) setState(() { aiming = false; completed = true; });
    }
  }

  Future<void> _openRecords() async {
    if (aiming) {
      await _stopCamera();
      if (!mounted) return;
      setState(() => aiming = false);
    }
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) =>
        HomePage(latitude: position?.latitude, longitude: position?.longitude,
          station: observer)));
    final current = await SessionRepository.active();
    final activeRelay = await RelayStore.read();
    if (mounted) {
      setState(() {
        session = current;
        if (relay?.memberId != activeRelay?.memberId) {
          relay = activeRelay;
          receivedStars = {};
          heldReadings = {};
          supersededReadings = {};
          completed = false;
          error = null;
        }
        _updateTargets();
      });
    }
  }

  Future<void> _openWebResults() async {
    final code = relay?.code;
    if (code == null) return;
    final page = Uri.https('roundhound.info', '/shapeify/',
      {'group': code, 'view': 'flat'});
    try {
      if (await launchUrl(page, mode: LaunchMode.externalApplication)) return;
    } catch (_) { // Report a readable address below.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open web results. Visit $page')));
    }
  }

  Future<void> _openSessions([GroupEntry? entry]) async {
    if (aiming) {
      await _stopCamera();
      if (!mounted) return;
      setState(() => aiming = false);
    }
    if (!mounted) return;
    final openCamera = await Navigator.push<bool>(context,
        MaterialPageRoute(builder: (_) => RelayGroupPage(
          latitude: position?.latitude, longitude: position?.longitude, entry: entry)));
    final current = await SessionRepository.active();
    final newRelay = await RelayStore.read();
    final held = newRelay == null ? <String>{} : await RelaySync.awaitingReview(newRelay);
    final superseded = newRelay == null ? <String>{} : await RelaySync.supersededReadings(newRelay);
    if (mounted) {
      final station = newRelay?.tag ?? observer;
      final seen = current.observations.where((reading) =>
        reading.observer == station && !superseded.contains(reading.id))
          .map((reading) => reading.starId).toSet();
      final hasAll = current.plan?.stars.every(seen.contains) ?? false;
      setState(() { session = current; relay = newRelay;
        heldReadings = held;
        supersededReadings = superseded;
        receivedStars = {};
        observer = station;
        completed = hasAll;
        _updateTargets(); });
    }
    if (openCamera == false && mounted) {
      await _openRecords();
    } else if (openCamera == true && mounted) {
      await _locate();
      if (!mounted || position == null) return;
      if (!includedInPlan || !plannedWindowOpen || !darkNow || !sharedStarsVisibleNow) {
        setState(() => error = 'Camera guide opens at the shared time, after dark, when all three stars are visible.');
      }
    } else if (mounted && position == null && (newRelay != null || current.plan != null)) {
      unawaited(_locate());
    }
  }

  void _openSettings() {
    unawaited(_showPrivacyNotice());
  }

  Future<void> _showPrivacyNotice({bool firstRun = false}) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: !firstRun,
      builder: (context) => PopScope(
        canPop: !firstRun,
        child: AlertDialog(
          title: const Text('How Shape-ify uses your phone'),
          scrollable: true,
          content: const Text(
            'Camera gives you a live view to help you line up the star. '
            'You confirm the sighting yourself. Shape-ify takes and saves no photos.\n\n'
            'Location helps find stars visible from your observing site and place '
            'your observations. For group observations, Shape-ify sends an '
            'approximate location. The public map shifts that position again. '
            'Your exact location is not shown publicly.\n\n'
            'Motion sensors help measure the direction and elevation your phone '
            'was pointing when you confirmed the sighting.\n\n'
            'Sandpiper Capital Investments uses this information to run Shape-ify '
            'and produce observation results. You’ll be asked about access when '
            'you use the relevant features, and you can choose what to allow.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(firstRun ? 'Continue' : 'Close'),
            ),
          ],
        ),
      ),
    );
  }

  @override void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    refreshTimer?.cancel();
    relayTimer?.cancel();
    accelerometerSubscription?.cancel();
    magnetometerSubscription?.cancel();
    camera?.dispose();
    super.dispose();
  }

  Widget _captureView(BuildContext context, SkyTarget? target,
      double? azTurn, double? upTurn) {
    final reading = direction;
    final guide = <String>[
      if (azTurn != null && azTurn.abs() >= 18)
        'Turn ${azTurn > 0 ? 'right' : 'left'} ${azTurn.abs().round()}°',
      if (upTurn != null && upTurn.abs() >= 18)
        'Aim ${upTurn > 0 ? 'higher' : 'lower'} ${upTurn.abs().round()}°',
    ];
    final theme = Theme.of(context);
    final controller = camera!;
    const edge = Color(0xFFFF292F);
    Widget cue(Alignment alignment, bool vertical) => Align(
      alignment: alignment,
      child: FractionallySizedBox(
        widthFactor: vertical ? null : .72,
        heightFactor: vertical ? .72 : null,
        child: Container(
          width: vertical ? 4 : null,
          height: vertical ? null : 4,
          decoration: BoxDecoration(
            color: edge,
            borderRadius: BorderRadius.circular(4),
            boxShadow: const [BoxShadow(color: edge, blurRadius: 14, spreadRadius: 2)],
          ),
        ),
      ),
    );

    return ColoredBox(
      color: const Color(0xFF040711),
      child: Column(children: [
        Row(children: [
          IconButton(
            tooltip: 'Exit star capture',
            icon: const Icon(Icons.arrow_back),
            onPressed: captureInProgress ? null : () async {
              await _stopCamera();
              if (mounted) setState(() => aiming = false);
            },
          ),
          Expanded(child: Column(children: [
            Text('Observe Star ${starIndex + 1} of ${stars.length}'),
            Text(target?.star.name ?? stars[starIndex].star.name,
              style: theme.textTheme.titleLarge),
          ])),
          const SizedBox(width: 48),
        ]),
        const SizedBox(height: 8),
        Expanded(child: ClipRect(child: Stack(fit: StackFit.expand, children: [
          FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: controller.value.previewSize!.height,
              height: controller.value.previewSize!.width,
              child: CameraPreview(controller),
            ),
          ),
          IgnorePointer(child: Stack(fit: StackFit.expand, children: [
            if (azTurn != null && azTurn.abs() >= 18)
              cue(azTurn > 0 ? Alignment.centerRight : Alignment.centerLeft, true),
            if (upTurn != null && upTurn.abs() >= 18)
              cue(upTurn > 0 ? Alignment.topCenter : Alignment.bottomCenter, false),
            const Center(child: CustomPaint(
              size: Size.square(82), painter: _StarReticle())),
          ])),
        ]))),
        Padding(padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
          child: Column(children: [
            Text(reading == null ? 'Waiting for motion and compass sensors…'
                : guide.isNotEmpty ? guide.join(' · ')
                : stable ? 'Steady · Confirm the star by eye'
                  : 'Centre the star and hold steady',
              textAlign: TextAlign.center,
              style: TextStyle(color: reading != null && stable && guide.isEmpty
                ? const Color(0xFFB2EE77) : Colors.white)),
            const SizedBox(height: 4),
            Text('Confirm the star by eye. The compass guide is approximate.',
              textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
            const SizedBox(height: 4),
            Card(child: Padding(padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Expanded(child: Text(
                  'Elevation\n${reading == null ? '—' : '${reading.altitudeDeg.toStringAsFixed(1)}°'}',
                  textAlign: TextAlign.center)),
                Expanded(child: Text(
                  'Azimuth (magnetic)\n${reading == null ? '—' : '${reading.magneticAzimuthDeg.toStringAsFixed(1)}°'}',
                  textAlign: TextAlign.center)),
              ]))),
            const SizedBox(height: 4),
            IconButton(
              tooltip: captureInProgress ? 'Recording reading' : 'Record centred star',
              onPressed: reading == null || captureInProgress ? null : _capture,
              iconSize: 48,
              color: Colors.white,
              disabledColor: Colors.grey,
              icon: const Icon(Icons.radio_button_checked),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _observationReady(BuildContext context) {
    final theme = Theme.of(context);
    final plan = session?.plan;
    final fix = position;
    final local = MaterialLocalizations.of(context);
    String formatTime(DateTime utc) {
      final at = utc.toLocal();
      return '${local.formatShortDate(at)} · '
          '${local.formatTimeOfDay(TimeOfDay.fromDateTime(at))}';
    }

    final window = plan?.windows.firstOrNull;
    final canStart = includedInPlan && plannedWindowOpen &&
        darkNow && sharedStarsVisibleNow;
    final status = !includedInPlan ? 'Waiting for a group plan for this station.'
        : !plannedWindowOpen ? 'Capture opens during your observing window.'
        : !darkNow ? 'Waiting for dark skies at this station.'
        : !sharedStarsVisibleNow ? 'Waiting for all three stars to reach usable elevations.'
        : null;

    Widget check(String label, String value, bool? ready) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(children: [
        Icon(ready == true ? Icons.check_circle
          : ready == false ? Icons.error_outline : Icons.radio_button_unchecked,
          size: 18, color: ready == true ? const Color(0xff91dd56) : null),
        const SizedBox(width: 8),
        Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
        Expanded(child: Text(value, textAlign: TextAlign.end,
          style: theme.textTheme.bodySmall)),
      ]),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Center(child: Image.asset('assets/shapeify-signature.png',
          width: 154, excludeFromSemantics: true)),
        const SizedBox(height: 10),
        Text('Prepare to Observe', textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge),
        if (relay != null)
          Text(relay!.code, textAlign: TextAlign.center,
            style: theme.textTheme.labelLarge),
        const SizedBox(height: 12),
        if (error != null)
          Text(error!, style: TextStyle(color: theme.colorScheme.error)),
        if (supersededReadings.isNotEmpty)
          const Text('The organiser requested new readings. Your originals are saved.'),
        Card(child: Column(children: [
          check('GPS location', fix == null ? 'Waiting for location'
            : '$observer · about ${fix.accuracy.round()} m accuracy', fix != null),
          check('Rear camera', rearCameraAvailable == null ? 'Unchecked'
            : rearCameraAvailable! ? 'Detected' : 'Unavailable', rearCameraAvailable),
          check('Motion and compass', motionAvailable == null ? 'Unchecked'
            : motionAvailable! ? 'Responding' : 'Unavailable', motionAvailable),
          check('Heading', 'Magnetic · uncalibrated', null),
          check('Stability', 'Checked in the camera view', null),
          check('Target stars', plan?.stars.join(' · ') ?? 'Awaiting selection',
            plan == null ? null : true),
        ])),
        if (plan != null)
          Card(child: ListTile(
            leading: const Icon(Icons.schedule),
            title: const Text('Observation Window'),
            subtitle: Text(window == null
              ? '${formatTime(plan.targetUtc)} (±45 min)'
              : '${formatTime(window.startUtc)} – ${formatTime(window.endUtc)}'),
          )),
        if (status != null) Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(status, style: theme.textTheme.bodySmall),
        ),
        if (fix == null)
          FilledButton(onPressed: locating ? null : _locate,
            child: Text(locating ? 'Finding your location…' : 'Use My Location'))
        else if (completed)
          FilledButton(onPressed: _openRecords, child: const Text('View Results'))
        else
          FilledButton(onPressed: canStart ? _start : null,
            child: const Text('Start Observation')),
        if (fix != null)
          TextButton(onPressed: checkingDevice ? null : _checkDevice,
            child: Text(checkingDevice ? 'Checking device…' : 'Check Device')),
        if (completed && relay != null && session?.id == relay!.code)
          TextButton(onPressed: _openWebResults, child: const Text('View Results on Website')),
      ],
    );
  }

  @override Widget build(BuildContext context) {
    final p = position;
    if (!loading && !aiming && session?.plan == null) {
      return Scaffold(
        backgroundColor: const Color(0xff080d18),
        body: SafeArea(
          child: WelcomeHome(
            groupCode: relay?.code,
            hasLocation: p != null,
            error: error,
            onGroup: () => _openSessions(relay == null ? GroupEntry.create : null),
            onJoin: () => _openSessions(GroupEntry.join),
            onResults: _openRecords,
            onSettings: _openSettings,
          ),
        ),
      );
    }
    final target = aiming && p != null && starIndex < stars.length
        ? SkyGuide.horizontal(stars[starIndex].star, p.latitude, p.longitude,
            DateTime.now().toUtc()) : null;
    final azTurn = target != null && direction != null
        ? SkyGuide.angularDelta(target.azimuthDeg,
            direction!.magneticAzimuthDeg) : null;
    final upTurn = target != null && direction != null
        ? target.altitudeDeg - direction!.altitudeDeg : null;
    final liveCapture = aiming && camera?.value.isInitialized == true;
    return Scaffold(appBar: liveCapture ? null : AppBar(title: const Text('Shape-ify'),
        actions: [IconButton(tooltip: 'Group sessions', icon: const Icon(Icons.group_outlined),
          onPressed: _openSessions),
          IconButton(tooltip: 'Results & sharing',
            onPressed: session == null ? null : _openRecords,
            icon: const Icon(Icons.insights_outlined))]),
      body: SafeArea(child: loading
          ? const Center(child: CircularProgressIndicator())
          : aiming && camera != null && camera!.value.isInitialized
              ? _captureView(context, target, azTurn, upTurn)
              : aiming && demo
                  ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 18),
                      Text('Measuring star ${starIndex + 1} of ${stars.length}: '
                        '${stars[starIndex].star.name}'),
                      const Text('Moving to the next star…'),
                    ]))
                  : completed && relay != null
                    ? _reviewReadings()
                    : _observationReady(context)));
  }
}

class _StarReticle extends CustomPainter {
  const _StarReticle();

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = size.width * .36;
    final stroke = Paint()
      ..color = const Color(0xFFFF464B)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(centre, radius, stroke);
    for (final axis in const [Offset(1, 0), Offset(-1, 0), Offset(0, 1), Offset(0, -1)]) {
      canvas.drawLine(centre + axis * (radius - 5),
        centre + axis * (radius + 8), stroke);
    }
  }

  @override
  bool shouldRepaint(covariant _StarReticle oldDelegate) => false;
}
