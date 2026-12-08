import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import 'package:url_launcher/url_launcher.dart';
import '../measurement/observation.dart';
import '../protocol/session.dart';
import '../protocol/session_repository.dart';
import '../protocol/relay_client.dart';
import '../protocol/group_plan.dart';
import 'relay_group_page.dart';
import '../solver/comparison.dart';
import '../reconstruction/layout.dart';
import '../reconstruction/measured_ground.dart';
import '../reconstruction/spatial_vector.dart';
import '../reconstruction/station_results_fit.dart';
import '../astronomy/visibility.dart' as star;
import 'station_diagram.dart';
import 'result_plots.dart';
import 'scroll_cues.dart';

class HomePage extends StatefulWidget {
  final double? latitude, longitude;
  final String? station;
  const HomePage({super.key, this.latitude, this.longitude, this.station});
  @override State<HomePage> createState() => _HomePageState();
}

class _GroupSharePage extends StatefulWidget {
  const _GroupSharePage({
    required this.groupCode, required this.export, required this.save,
    required this.finalResults,
  });
  final String groupCode;
  final bool finalResults;
  final Future<void> Function(BuildContext) export;
  final Future<File> Function() save;

  @override
  State<_GroupSharePage> createState() => _GroupSharePageState();
}

class _GroupSharePageState extends State<_GroupSharePage> {
  bool shareRecords = false;
  bool saving = false;
  File? saved;

  Rect _shareOrigin(BuildContext context) {
    final box = context.findRenderObject() as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _save() async {
    setState(() => saving = true);
    try {
      final file = await widget.save();
      if (mounted) setState(() => saved = file);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save this copy.')),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = Uri.https('roundhound.info', '/shapeify/', {
      'group': widget.groupCode, 'view': 'flat',
    });
    return Scaffold(
      appBar: AppBar(title: const Text('Review & Share')),
      body: SafeArea(child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Icon(widget.finalResults ? Icons.check_circle : Icons.insights_outlined, size: 44),
          Text(widget.finalResults ? 'Group Complete' : 'Interim Results',
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          Text(widget.groupCode, textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Builder(builder: (buttonContext) => OutlinedButton.icon(
            onPressed: () => SharePlus.instance.share(ShareParams(
              text: 'Shape-ify group ${widget.groupCode}\n$link',
              sharePositionOrigin: _shareOrigin(buttonContext),
            )),
            icon: const Icon(Icons.share_outlined),
            label: const Text('Share Results'),
          )),
          CheckboxListTile(
            value: shareRecords,
            onChanged: (value) => setState(() => shareRecords = value ?? false),
            title: const Text('Share observation records'),
            subtitle: const Text('The CSV includes observer tags, UTC times, angles and uncertainties.'),
          ),
          Builder(builder: (buttonContext) => OutlinedButton.icon(
            onPressed: shareRecords ? () => widget.export(buttonContext) : null,
            icon: const Icon(Icons.file_download_outlined),
            label: const Text('Export Data (CSV)'),
          )),
          OutlinedButton.icon(
            onPressed: saving ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: Text(saving ? 'Saving…' : 'Save to Device'),
          ),
          if (saved != null)
            const Text('A copy is saved in Shape-ify on this phone.'),
          const SizedBox(height: 12),
          FilledButton(onPressed: () => Navigator.pop(context, true),
            child: const Text('New Group')),
        ],
      )),
    );
  }
}
class _HomePageState extends State<HomePage> {
  ExperimentSession? session;
  RelayIdentity? relay;
  Set<String> superseded = {};
  bool arrows = true, exportConsent = false;
  int selected = 0;
  int resultsStage = 0;
  bool finalResults = false;
  @override void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final current = await SessionRepository.active();
      final activeRelay = await RelayStore.read();
      final replaced = activeRelay == null ? <String>{}
          : await RelaySync.supersededReadings(activeRelay);
      final finished = activeRelay != null && await RelaySync.resultsAreFinal(activeRelay);
      if (mounted) {
        setState(() {
          session = current;
          relay = activeRelay;
          superseded = replaced;
          finalResults = finished;
        });
      }
    } catch (_) {
      if (mounted) setState(() => session = ExperimentSession(const Uuid().v4(), 'Star angle experiment', []));
    }
  }
  Future<void> _save() => SessionRepository.save(session!);
  void _message(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _openWebResults(String groupCode, bool globe) async {
    final page = Uri.https('roundhound.info', '/shapeify/',
      {'group': groupCode, 'view': globe ? 'globe' : 'flat'});
    try {
      if (!await launchUrl(page, mode: LaunchMode.externalApplication) && mounted) {
        _message('Could not open web results. Visit $page');
      }
    } catch (_) {
      if (mounted) _message('Could not open web results. Visit $page');
    }
  }

  Future<void> _add() async {
    final fields = List.generate(10, (_) => TextEditingController());
    final labels = ['Observer', 'Star name / ID', 'Latitude °', 'Longitude °', 'Elevation m', 'Instrument height m', 'Star altitude °', 'True azimuth °', 'Angular uncertainty °', 'Position uncertainty m'];
    fields[5].text='1.5'; fields[8].text='1'; fields[9].text='10';
    final method = TextEditingController(text: 'Manual sighting, leveled horizon, true north');
    final notes = TextEditingController();
    DateTime time = DateTime.now().toUtc(); bool naked = false;
    final result = await showDialog<Observation>(context: context, builder: (dialogContext) => StatefulBuilder(builder: (context, update) => AlertDialog(
      title: const Text('Record a naked-eye sighting'),
      content: SizedBox(width: math.min(460, MediaQuery.sizeOf(context).width * 0.52), child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Enter measured angles. Azimuth must be corrected to true north. UTC is captured now; adjust it if your sighting was earlier.'),
        for (var i=0;i<fields.length;i++) TextField(controller: fields[i], keyboardType: i<2 ? TextInputType.text : const TextInputType.numberWithOptions(decimal:true,signed:true), decoration: InputDecoration(labelText: labels[i])),
        TextField(controller: method, decoration: const InputDecoration(labelText: 'Measurement method')),
        TextField(controller: notes, decoration: const InputDecoration(labelText: 'Conditions / notes')),
        ListTile(title: const Text('Observation time (UTC)'), subtitle: Text(time.toIso8601String()), trailing: const Icon(Icons.schedule), onTap: () async {
          final d = await showDatePicker(context: context, initialDate: time, firstDate: DateTime(2000), lastDate: DateTime.now().add(const Duration(days: 1)));
          if (d == null || !context.mounted) return;
          final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(time));
          if (t != null) update(() => time = DateTime.utc(d.year,d.month,d.day,t.hour,t.minute));
        }),
        CheckboxListTile(value: naked, onChanged: (v) => update(() => naked=v??false), title: const Text('I saw this star directly with my unaided eyes')),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: () {
        try {
          double number(int i) => double.parse(fields[i].text.trim());
          final o = Observation(id: const Uuid().v4(), observer: fields[0].text.trim(), starId: fields[1].text.trim(),
            latitude: number(2), longitude: number(3), elevationM: number(4), instrumentHeightM: number(5),
            altitudeDeg: number(6), azimuthDeg: number(7), angularUncertaintyDeg: number(8),
            positionUncertaintyM: number(9), method: method.text.trim(), notes: notes.text.trim(),
            observedUtc: time, nakedEyeConfirmed: naked);
          final errors=o.validate();
          if (errors.isNotEmpty) { _message(errors.join('; ')); return; }
          Navigator.pop(context, o);
        } catch (_) { _message('Enter valid numbers in all numeric fields'); }
      }, child: const Text('Add'))],
    )));
    for (final c in [...fields,method,notes]) { c.dispose(); }
    if (result == null || !mounted) return;
    setState(() {
      session = session!.withObservation(result);
      selected = StationLayout.arrange(session!.observations).indexWhere((station) =>
          station.observation.observer.trim().toLowerCase() ==
          result.observer.trim().toLowerCase());
    });
    await _save();
  }

  Future<void> _import() async {
    final c=TextEditingController();
    final pasted=await showDialog<String>(context:context,builder:(context)=>AlertDialog(title:const Text('Import from another phone'),
      content:SizedBox(width:math.min(480, MediaQuery.sizeOf(context).width * 0.52),child:Column(mainAxisSize:MainAxisSize.min,children:[const Text('Only import records from people you trust. Their locations and notes will be saved on this phone.'),TextField(controller:c,maxLines:8,decoration:const InputDecoration(hintText:'Paste session JSON'))])),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(context,c.text),child:const Text('Import'))]));
    if (pasted==null || !mounted) return;
    try {
      final incoming=ExperimentSession.decode(pasted);
      if (incoming.id != session!.id) {
        throw const FormatException('Different session ID. Join that group first.');
      }
      final before = session!.observations.length;
      setState(() => session = session!.merge(incoming));
      await _save();
      if (mounted) _message('Added ${session!.observations.length - before} new sighting(s)');
    } catch(e) { _message('Import failed: $e'); }
  }
  Future<void> _export() async {
    if (!exportConsent) { _message('Review and tick the sharing consent box first'); return; }
    await SharePlus.instance.share(ShareParams(
      text: session!.encode(includeSites: false),
      subject: 'Shape-ify ${session!.title}'));
  }

  String _groupCsv(ExperimentSession group) {
    String cell(Object value) {
      var text = value.toString();
      if (value is String && RegExp(r'^\s*[=+@-]').hasMatch(text)) {
        text = "'$text";
      }
      return '"${text.replaceAll('"', '""')}"';
    }
    return [
      'observer,star,utc,elevation_deg,azimuth_deg,heading_reference,uncertainty_deg,simulated,status',
      for (final o in group.observations)
        [o.observer, o.starId, o.observedUtc.toIso8601String(), o.altitudeDeg,
          o.azimuthDeg, o.azimuthReference, o.angularUncertaintyDeg, o.simulated,
          superseded.contains(o.id) ? 'superseded' : 'current']
          .map(cell).join(','),
    ].join('\r\n');
  }

  Future<void> _exportGroupCsv(ExperimentSession group, BuildContext context) async {
    final box = context.findRenderObject() as RenderBox;
    final name = 'Shape-ify-${group.id}.csv';
    await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(utf8.encode(_groupCsv(group)), mimeType: 'text/csv')],
      fileNameOverrides: [name],
      subject: name,
      sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
    ));
  }

  Future<void> _openSharePage(ExperimentSession group) async {
    final startNew = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => _GroupSharePage(
        groupCode: group.id,
        finalResults: finalResults,
        export: (context) => _exportGroupCsv(group, context),
        save: () async {
          final directory = await getApplicationDocumentsDirectory();
          final safeId = group.id.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '_');
          final file = File('${directory.path}/Shape-ify-$safeId.csv');
          await file.writeAsString(_groupCsv(group), flush: true);
          return file;
        },
      ),
    ));
    if (startNew != true || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Start a New Group?'),
        content: const Text('Your previous group readings will stay on this phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Start New Group')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await RelayStore.clear();
    // Start at Home without losing the prior session from local history.
    await SessionRepository.create(const Uuid().v4(), 'Star angle experiment');
    if (mounted) Navigator.pop(context);
  }

  @override Widget build(BuildContext context) {
    final s=session;
    if (s==null) return const Scaffold(body:Center(child:CircularProgressIndicator()));
    final online = relay != null && relay!.code == s.id;
    final activeReadings = online
        ? s.observations.where((o) => !superseded.contains(o.id)).toList()
        : s.observations;
    final pairs=ComparisonSolver.all(activeReadings);
    final stations = StationLayout.arrange(activeReadings);
    final fittedNormals = online
        ? stations.map((station) => StationResultsFit.orientation(station.observations))
            .whereType<MeasuredGround>().map((orientation) => orientation.up).toList()
        : <SpatialVector>[];
    final normalSum = fittedNormals.fold(SpatialVector.zero, (sum, normal) => sum + normal);
    final commonPlaneRms = fittedNormals.length >= 2 && normalSum.length > 1e-9
        ? math.sqrt(fittedNormals.map((normal) =>
            math.pow(math.acos(normal.dot(normalSum.unit).clamp(-1.0, 1.0)), 2))
            .reduce((a, b) => a + b) / fittedNormals.length) * 180 / math.pi
        : null;
    final assembled = AssemblyLayout.ready(stations, s.plan?.stars,
        s.plan?.siteCount, s.plan?.excludedStations ?? const []);
    return Scaffold(appBar:AppBar(title:const Text('Results'),
      actions: [IconButton(tooltip: 'Group sessions',
        icon: const Icon(Icons.group_outlined), onPressed: () async {
          await Navigator.push(context,
              MaterialPageRoute(builder: (_) => RelayGroupPage(
                  latitude: widget.latitude, longitude: widget.longitude)));
          final current = await SessionRepository.active();
          final activeRelay = await RelayStore.read();
          final replaced = activeRelay == null ? <String>{}
              : await RelaySync.supersededReadings(activeRelay);
          final finished = activeRelay != null && await RelaySync.resultsAreFinal(activeRelay);
          if (mounted) {
            setState(() {
              session = current;
              relay = activeRelay;
              superseded = replaced;
              selected = 0;
              resultsStage = 0;
              finalResults = finished;
            });
          }
        })]),
      floatingActionButton:online ? null : FloatingActionButton.extended(onPressed:_add,label:const Text('Add sighting'),icon:const Icon(Icons.add)),
      body:ActionFirstScroll(actionId: online ? 'results-${s.id}' : null,
        builder: (scrollController) => ListView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 36), children:[
        if (online) ...[
          Text(s.id, textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('Overview')),
              ButtonSegment(value: 1, label: Text('Flat Plot')),
              ButtonSegment(value: 2, label: Text('3D View')),
            ],
            showSelectedIcon: false,
            selected: {resultsStage},
            onSelectionChanged: (stages) => setState(() => resultsStage = stages.single),
          ),
          const SizedBox(height: 10),
        ],
        if (online && resultsStage == 0) ...[
          Card(child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Group Results · ${s.id}', style: Theme.of(context).textTheme.titleLarge),
              Text(finalResults ? 'Final result' : 'Interim result'),
              Text('${stations.length} observers · ${activeReadings.length} observations'),
              Text('${fittedNormals.length} station orientations fitted'),
              Text('${s.plan?.settings.measurementLabel ?? 'Gravity-referenced'} · '
                '${GroupSettings.distanceLabel} constraints'),
              if (commonPlaneRms != null && s.plan?.settings.commonPlane == true)
                Text('Common-plane disagreement: ${commonPlaneRms.toStringAsFixed(2)}° RMS'),
              if (activeReadings.any((o) => o.azimuthReference == 'magnetic'))
                const Text('Contains magnetic headings. Review fit residuals before interpreting the plots.'),
            ]),
          )),
          if (stations.isEmpty)
            const Text('Waiting for your group to complete its readings.')
          else ...[
            FilledButton(onPressed: () => setState(() => resultsStage = 1),
              child: const Text('Open Flat Plot')),
            OutlinedButton(onPressed: () => _openDetails(activeReadings),
              child: const Text('View Observation Details')),
            OutlinedButton(onPressed: () => _openSharePage(s),
              child: const Text('Review & Share')),
          ],
        ] else if (online) ...[
          ResultPlots(stations: stations,
            key: ValueKey('${s.id}-$resultsStage'),
            initial3D: resultsStage == 2,
            onStageChanged: (show3D) => setState(() => resultsStage = show3D ? 2 : 1),
            sessionId: s.id,
            description: 'Each phone updates its plots as readings arrive. Reserved stations join the final result within 48 hours. Candidate views are illustrative.',
            onWebView: RegExp(r'^[A-Z]{5}$').hasMatch(s.id)
              ? (globe) => _openWebResults(s.id, globe) : null,
            onCheckAgain: () => Navigator.pop(context)),
          if (stations.isNotEmpty && resultsStage == 2)
            FilledButton(onPressed: () => _openSharePage(s),
              child: const Text('Review & Share')),
        ] else ...[
          const Text('Every phone builds the same picture',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
          Text('Session ID: ${s.id}',style:Theme.of(context).textTheme.bodySmall),
          const SizedBox(height:8),
          const Text('Each station appears as its sightings arrive. The arrangement is illustrative, not a recovered ground shape.'),
          SwitchListTile(title:const Text('Show ground-anchored direction arrows'),value:arrows,onChanged:(v)=>setState(()=>arrows=v)),
          SizedBox(height:340,child:Card(clipBehavior:Clip.hardEdge,
            child:StationDiagram(key:ValueKey(s.id),points:stations,
              arrows:arrows,assemble:assembled,star:s.plan?.stars.first,
              selected:selected,onSelect:(i)=>setState(()=>selected=i)))),
          const Text('Arrow direction: reported azimuth from local north. Arrow length: reported star altitude in degrees, not physical height.'),
        ],
        if (!online && stations.isEmpty) const Text('Add a sighting to start.'),
        if (!online && stations.isNotEmpty) ...[
          const SizedBox(height:12), const Text('Stations',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),
          for(var i=0;i<stations.length;i++) ListTile(selected:i==selected,onTap:()=>setState(()=>selected=i),
            title:Text(stations[i].observation.observer),
            subtitle:Text('${stations[i].observations.length} sighting(s) · ${stations[i].observations.map((o) => o.starId).toSet().join(', ')}')),
          Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Selected: ${stations[math.min(selected,stations.length-1)].observation.observer}'),
            for (final o in stations[math.min(selected,stations.length-1)].observations)
              Padding(padding: const EdgeInsets.only(top: 8), child:Text('${o.starId} · ${o.altitudeDeg.toStringAsFixed(1)}° high · ${o.azimuthDeg.toStringAsFixed(1)}° ${o.azimuthReference} azimuth\n'
                '${o.observedUtc.toIso8601String()} · ${o.latitude}, ${o.longitude}\n'
                '${o.simulated ? '' : '${star.Visibility.status(o)} · ${o.method}\n${o.notes}'}')),
          ]))),
        ],
        if (!online) ...[
        const SizedBox(height:12),const Text('Comparable sightings',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),
        if(pairs.isEmpty) const Text('Waiting for the same star to be measured at two locations. Measurements can be made on different nights.'),
        for(final p in pairs) Card(child:ListTile(title:Text('${p.a.observer} ↔ ${p.b.observer} · ${p.a.starId}'),
          subtitle:Text('Raw local-ray angle: ${p.raySeparationDeg.toStringAsFixed(2)}° (different observation times are not directly comparable)${p.magneticReference ? ' (magnetic headings; uncorrected)' : ''}\n'
            'Catalog/time-model residual difference: ${p.modelDependentResidualDifferenceDeg == null ? 'unavailable for these readings' : '${p.modelDependentResidualDifferenceDeg!.toStringAsFixed(2)}°'}\n'
            'Approximate GPS reference separation: ${(p.baselineM/1000).toStringAsFixed(2)} km${p.baselineApproximate ? ' (short-range approximation only)' : ''}\n'
            'The catalog residual uses an Earth-rotation/geodetic reference model; it is not independent proof of ground shape.'))),
        const Divider(),
        CheckboxListTile(value:exportConsent,onChanged:(v)=>setState(()=>exportConsent=v??false),
          title:const Text('I agree to share precise locations, times and notes with the group'),
          subtitle:const Text('The recipient can retain and forward this information. Review records above first.')),
        Wrap(spacing:12,children:[OutlinedButton.icon(onPressed:_import,icon:const Icon(Icons.file_download),label:const Text('Paste group JSON')),
          FilledButton.icon(onPressed:_export,icon:const Icon(Icons.share),label:const Text('Send JSON to everyone'))]),
        ],
        const SizedBox(height:90),
      ])));
  }

  Future<void> _openDetails(List<Observation> observations) =>
      Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Observation Details')),
          body: SafeArea(child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final reading in observations)
                Card(child: ListTile(
                  title: Text('${reading.observer} · ${reading.starId}'),
                  subtitle: Text('${reading.altitudeDeg.toStringAsFixed(1)}° elevation · '
                    '${reading.azimuthDeg.toStringAsFixed(1)}° ${reading.azimuthReference} azimuth\n'
                    '${reading.observedUtc.toIso8601String()} · '
                    '±${reading.angularUncertaintyDeg.toStringAsFixed(1)}°'
                    '${reading.simulated ? ' · Simulated' : ''}'),
                )),
            ],
          )),
        ),
      ));
}
