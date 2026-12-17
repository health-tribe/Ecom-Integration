import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'package:health_tribe_app/core/services/story_service.dart';
import 'package:health_tribe_app/features/commerce/data/models/delivery_address.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';

import '../../domain/models/discover_challenge_model.dart';
import '../../domain/models/official_challenge_overview.dart';
import '../../providers/running_sync_coordinator.dart';
import '../../services/run_challenge_store.dart';
import '../../services/run_tracker.dart';
import '../../services/run_your_way_widget.dart';
import '../widgets/challenge_shared_widgets.dart';
import '../widgets/run_challenge_ui.dart';
import '../widgets/run_history_section.dart';
import '../widgets/run_post_flow.dart';
import '../widgets/run_r01_widgets.dart';
import '../widgets/run_route_preview.dart';
import '../widgets/run_sync_status_card.dart';
import 'run_tracking_page.dart';
import 'widget_setup_screen.dart';

const localRunChallengeCard = DiscoverChallenge(
  localPromotion: LocalChallengePromotion.running,
  id: 'local_run_your_way',
  title: 'Run your way',
  description: 'Track outdoor runs with GPS and save your routes privately.',
  category: 'Activity',
  tags: ['Running', 'Fitness'],
  participantCount: 0,
  assetPath: runArtwork,
  duration: 'Anytime',
  goalPrefix: null,
  goalValue: null,
  goalUnit: null,
  goalSuffix: 'GPS activity',
  cardImageBgColor: '#FFFBDE',
);

const _runHeroColor = Color(0xFFFFFBDE);

class RunChallengePage extends ConsumerStatefulWidget {
  const RunChallengePage({
    super.key,
    required this.accountId,
    this.officialConfig,
    this.store,
    this.embeddedInKlik = false,
    this.cameraPicker,
    this.bottomPadding = 18.0,
    this.now,
  });
  final String accountId;
  final OfficialRunConfig? officialConfig;
  final RunChallengeStore? store;
  final bool embeddedInKlik;
  final Future<XFile?> Function()? cameraPicker;
  final double bottomPadding;
  final DateTime Function()? now;

  @override
  ConsumerState<RunChallengePage> createState() => _RunChallengePageState();
}

class _RunChallengePageState extends ConsumerState<RunChallengePage> {
  late final _store = widget.store ?? RunChallengeStore(widget.accountId);
  DateTime? _joined;
  RunPlace? _destination;
  List<RunPrivacyZone> _zones = [];
  List<RecordedRun> _runs = [];
  Map<String, Map<String, dynamic>> _hiveHeaders = const {};
  RecordedRun? _draft;
  bool _hideMap = false;
  bool _autoPauseEnabled = false;
  bool _loaded = false;
  bool _failed = false;
  bool _expanded = true;
  bool _busy = false;

  bool get _active =>
      mounted && ref.read(walletAccountProvider) == widget.accountId;
  double? get _goalMeters {
    final cfg = widget.officialConfig;
    if (cfg == null || !cfg.target.isFinite || cfg.target <= 0) return null;
    return cfg.unit.toLowerCase() == 'km' ? cfg.target * 1000.0 : cfg.target;
  }

  int get _challengeDays =>
      widget.officialConfig?.durationDays ?? runChallengeDays;

  RunDailyProgress get _progress => RunDailyProgress(
    _joined,
    _runs,
    goalMeters: _goalMeters,
    challengeDays: _challengeDays,
  );
  Timer? _midnight;
  int get _day => _joined == null
      ? 1
      : runDayIndex(_joined!, DateTime.now()).clamp(1, _challengeDays).toInt();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _scheduleDayChange();
  }

  void _scheduleDayChange() {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(tomorrow.difference(now), () {
      if (!mounted) return;
      setState(() {});
      _scheduleDayChange();
    });
  }

  @override
  void dispose() {
    _midnight?.cancel();
    super.dispose();
  }

  Future<Map<String, Map<String, dynamic>>> _loadHiveHeaders() async {
    final rows = await _store.sessions({
      RunState.completed,
      RunState.pendingSync,
      RunState.syncFailed,
      RunState.synced,
      RunState.rejected,
      RunState.unverifiedLegacy,
    });
    return {
      for (final row in rows)
        if (row['id'] is String)
          row['id'] as String: Map<String, dynamic>.from(row),
    };
  }

  Future<void> _load() async {
    try {
      final data = await _store.recoverHistory();
      final draft = await _store.loadDraft();
      final headers = await _loadHiveHeaders();
      if (!_active) return;
      setState(() {
        _joined = DateTime.tryParse(data['joined'] as String? ?? '');
        _destination = data['destination'] == null
            ? null
            : RunPlace.fromJson(data['destination'] as Map<String, dynamic>);
        _zones = (data['zones'] as List? ?? [])
            .cast<Map<String, dynamic>>()
            .map(RunPrivacyZone.fromJson)
            .toList();
        _runs = (data['runs'] as List? ?? [])
            .cast<Map<String, dynamic>>()
            .map(RecordedRun.fromJson)
            .toList();
        _hiveHeaders = headers;
        _hideMap = data['hideMap'] == true;
        _autoPauseEnabled = data['autoPauseEnabled'] == true;
        _draft = _runs.any((run) => run.id == draft?.id) ? null : draft;
        _loaded = true;
        _failed = false;
      });
      if (_joined != null) unawaited(_offerWidget());
      unawaited(_syncPendingRuns());
    } catch (_) {
      if (_active) setState(() => _failed = true);
    }
  }

  Future<void> _syncPendingRuns({
    RunningSyncTrigger trigger = RunningSyncTrigger.challengePageOpened,
  }) async {
    try {
      await ref
          .read(runningSyncCoordinatorProvider)
          .syncNow(trigger: trigger, force: true);
    } catch (_) {
      // The coordinator retries transient failures.
    }
  }

  Future<void> _refreshHistory() async {
    try {
      final data = await _store.recoverHistory();
      final headers = await _loadHiveHeaders();
      if (!_active) return;
      unawaited(RunYourWayWidget.refresh(widget.accountId));
      setState(() {
        final latest = {for (final run in _runs) run.id: run};
        for (final row in (data['runs'] as List? ?? []).cast<Map<String, dynamic>>()) {
          final run = RecordedRun.fromJson(row);
          final current = latest[run.id];
          latest[run.id] = current == null ? run : current.withValidation(run);
        }
        _runs = latest.values.toList();
        _hiveHeaders = headers;
      });
    } catch (_) {
      // Keep local run history intact; pending/failed runs retry on next trigger.
    }
  }

  Future<void> _offerWidget() => AddChallengeWidgetPopup.showAfterLocalJoin(
    context,
    accountId: widget.accountId,
    challenge: localRunChallengeCard,
    isActive: () => _active,
    currentValue: _progress.metersOn(_day),
    currentDay: _day,
    promptId: 'run_your_way_android_widget_v1',
    statusText: _progress.complete ? 'Challenge complete' : "Today’s distance",
  );

  Future<void> _save({
    DateTime? joined,
    RunPlace? destination,
    List<RunPrivacyZone>? zones,
    List<RecordedRun>? runs,
    bool? hideMap,
    bool? autoPauseEnabled,
  }) async {
    if (!_active) throw StateError('Your account changed.');
    final nextJoined = joined ?? _joined;
    final nextDestination = destination ?? _destination;
    final nextZones = zones ?? _zones;
    final nextRuns = runs ?? _runs;
    final nextHideMap = hideMap ?? _hideMap;
    final nextAutoPause = autoPauseEnabled ?? _autoPauseEnabled;
    await _store.save({
      'joined': nextJoined?.toIso8601String(),
      'destination': nextDestination?.toJson(),
      'zones': nextZones.map((zone) => zone.toJson()).toList(),
      'runs': nextRuns.map((run) => run.toJson()).toList(),
      'hideMap': nextHideMap,
      'autoPauseEnabled': nextAutoPause,
    });
    final headers = await _loadHiveHeaders();
    unawaited(RunYourWayWidget.refresh(widget.accountId));
    if (_active)
      setState(() {
        _joined = nextJoined;
        _destination = nextDestination;
        _zones = nextZones;
        _runs = nextRuns;
        _hideMap = nextHideMap;
        _autoPauseEnabled = nextAutoPause;
        _hiveHeaders = headers;
      });
  }

  Future<void> _saveRun(RecordedRun run) {
    final next = [..._runs];
    final index = next.indexWhere((entry) => entry.id == run.id);
    if (index < 0) {
      next.add(run);
    } else {
      // A share review may have opened before sync reconciled the run.
      final current = next[index];
      next[index] = run.withValidation(current);
    }
    return _save(
      joined: widget.officialConfig != null ? (_joined ?? run.started) : _joined,
      runs: next,
    );
  }

  void _notice(String message) {
    if (_active)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _start() async {
    if (_busy || !_active) return;
    setState(() => _busy = true);
    try {
      if (!_active) return;
      final hasChallenge = widget.officialConfig != null && _goalMeters != null;
      final ready = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _ReadyPage(
            day: _day,
            totalDays: _challengeDays,
            hasChallenge: hasChallenge,
            recover: _draft != null,
            draft: _draft,
            startsChallenge: hasChallenge && _joined == null,
            hideMap: () => _hideMap,
            destination: () => _destination,
            zones: () => _zones,
            autoPause: () => _autoPauseEnabled,
            onToggleAutoPause: (value) => _save(autoPauseEnabled: value),
            onDestination: _editDestination,
            onPrivacy: _openPrivacy,
          ),
        ),
      );
      if (ready != true || !_active) return;
      final recordingDay = _draft == null || _joined == null
          ? _day
          : runDayIndex(_joined!, _draft!.started);
      final effectiveAutoPause =
          _draft?.autoPauseUsed == true ? true : _autoPauseEnabled;
      final saved = await Navigator.of(context).push<RecordedRun>(
        MaterialPageRoute(
          builder: (_) => RunTrackingPage(
            store: _store,
            day: recordingDay,
            metersBeforeRun: hasChallenge ? _progress.metersOn(recordingDay) : 0,
            subtitleOverride: hasChallenge
                ? 'Day $recordingDay of $_challengeDays · Run your way'
                : 'General activity · Run your way',
            autoPauseEnabled: effectiveAutoPause,
            destination: _destination,
            zones: List.of(_zones),
            draft: _draft,
          ),
        ),
      );
      if (!_active) return;
      if (saved == null) {
        final draft = await _store.loadDraft();
        if (_active) setState(() => _draft = draft);
        return;
      }
      await _saveRun(saved);
      await _store.saveDraft(null);
      unawaited(_syncPendingRuns(trigger: RunningSyncTrigger.runCompleted));
      if (!_active) return;
      setState(() => _draft = null);
      if (_active) {
        // Post-run summary + optional selfie journey applies identically to
        // KliK general runs, Discover general runs, official challenges,
        // online runs, offline runs, and recovered sessions.
        final shouldPromptSelfie =
            !saved.selfiePromptHandled && saved.photoPath == null;
        await _review(saved, promptSelfie: shouldPromptSelfie);
      }
      if (_active && _joined != null) await _offerWidget();
    } catch (_) {
      if (!_active) return;
      _notice(
        'Could not finish saving. Your recording can be resumed if a checkpoint was saved.',
      );
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editDestination() async {
    final selected = await _pickPlace();
    if (selected != null && _active) await _save(destination: selected.place);
  }

  Future<({RunPlace place, int radius})?> _pickPlace({bool zone = false}) {
    final addresses = ref.read(deliveryAddressRepositoryProvider);
    return Navigator.of(context).push<({RunPlace place, int radius})>(
      MaterialPageRoute(
        builder: (_) => _RunPlacePicker(addresses: addresses, zone: zone),
      ),
    );
  }

  Future<void> _openPrivacy() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => _PrivacyPage(
        zones: () => _zones,
        hideMap: () => _hideMap,
        onToggle: (value) => _save(hideMap: value),
        onRemove: (zone) =>
            _save(zones: _zones.where((entry) => entry != zone).toList()),
        onAdd: () async {
          final selected = await _pickPlace(zone: true);
          if (!_active || selected == null) return;
          final zone = RunPrivacyZone.around(selected.place, selected.radius);
          await _save(
            zones: [
              ..._zones.where((item) => item.place.name != zone.place.name),
              zone,
            ],
          );
        },
      ),
    ),
  );

  Future<String> _copyPhoto(XFile photo, String runId) async {
    if (!_active) throw StateError('Your account changed.');
    final srcFile = File(photo.path);
    if (!await srcFile.exists()) {
      throw const FileSystemException('Captured selfie file does not exist.');
    }
    final size = await srcFile.length();
    if (size <= 0) {
      throw const FileSystemException('Captured selfie file is empty.');
    }
    final root = await getApplicationSupportDirectory();
    if (!_active) throw StateError('Your account changed.');
    final accountSeg = Uri.encodeComponent(widget.accountId);
    final directory = await Directory(
      '${root.path}/run_photos/$accountSeg',
    ).create(recursive: true);
    final safeRunId = Uri.encodeComponent(runId);
    final destPath =
        '${directory.path}/${safeRunId}_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final copied = await srcFile.copy(destPath);
    if (!_active) {
      if (await copied.exists()) await copied.delete();
      throw StateError('Your account changed.');
    }
    return copied.path;
  }

  Future<void> _deletePreviousSelfieIfOwned(
    String? oldPath,
    String newPath,
  ) async {
    if (oldPath == null || oldPath == newPath) return;
    try {
      final root = await getApplicationSupportDirectory();
      final accountDirPrefix =
          '${root.path}/run_photos/${Uri.encodeComponent(widget.accountId)}/';
      if (!oldPath.startsWith(accountDirPrefix)) return;
      final oldFile = File(oldPath);
      if (await oldFile.exists()) await oldFile.delete();
    } catch (_) {
      // Best-effort cleanup of replaced selfie.
    }
  }

  Future<void> _review(RecordedRun run, {bool promptSelfie = false}) async {
    if (!_active) return;
    final hydrated = await _store.hydrateRun(run);
    if (!_active) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _RunSharePage(
          run: hydrated,
          completedDays: _progress.completedDays.length,
          zones: List.of(_zones),
          hideByDefault: _hideMap,
          promptSelfie: promptSelfie && !hydrated.selfiePromptHandled,
          onSelfiePromptSettled: (current) async {
            if (!_active) return current;
            final latest = _runs.firstWhere(
              (entry) => entry.id == current.id,
              orElse: () => current,
            );
            final marked = latest.withSelfiePromptHandled(true);
            await _saveRun(marked);
            return marked;
          },
          onPhoto: _chooseRunPhoto,
          onPost: _publish,
        ),
      ),
    );
  }

  Future<RecordedRun?> _chooseRunPhoto(RecordedRun run) async {
    if (!_active) return null;
    final photo = await Navigator.of(context).push<XFile>(
      MaterialPageRoute(
        builder: (_) => _RunPhotoReview(
          run: run,
          cameraPicker: widget.cameraPicker,
        ),
      ),
    );
    if (photo == null || !_active) return null;
    final previousPath = run.photoPath;
    final newPath = await _copyPhoto(photo, run.id);
    if (!_active) {
      await _deletePreviousSelfieIfOwned(newPath, previousPath ?? '');
      return null;
    }
    final updated = run.withPhoto(newPath).withSelfiePromptHandled(true);
    await _saveRun(updated);
    await _deletePreviousSelfieIfOwned(previousPath, newPath);
    return updated;
  }

  Future<void> _publish(
    RecordedRun run,
    RunVisibility visibility,
    List<List<RunCoordinate>> shared, {
    bool includePhoto = false,
    void Function(RunPostStage stage, {double? uploadProgress})? onStage,
    bool Function()? isCancelled,
  }) async {
    if (!_active) throw StateError('Your account changed.');
    if (isCancelled?.call() == true) {
      throw UploadCancelledException('Posting cancelled by user.');
    }
    if (visibility == RunVisibility.privateOnly) {
      await _saveRun(run.withPublication(visibility, const []));
      onStage?.call(RunPostStage.succeeded);
      return;
    }

    onStage?.call(RunPostStage.preparing);
    final stored = _runs.firstWhere(
      (entry) => entry.id == run.id,
      orElse: () => run,
    );
    if (stored.storyId != null) {
      onStage?.call(RunPostStage.succeeded);
      return;
    }

    final key = 'run-${run.id}';
    final route = visibility == RunVisibility.standard
        ? shared
        : const <List<RunCoordinate>>[];
    final caption =
        '${runDistance(run.meters)} · ${runTime(run.elapsed)} duration · '
        '${runPace(run.meters, run.elapsed)} avg pace\n#RunYourWay #Running';

    var pending = stored.visibility == RunVisibility.privateOnly
        ? run.withPublication(visibility, route, includePhoto: includePhoto)
        : stored;
    await _saveRun(pending);
    if (!_active) throw StateError('Your account changed.');

    Future<void> upload(File file, RunPostStage stage) async {
      if (!_active) throw StateError('Your account changed.');
      if (isCancelled?.call() == true) {
        throw UploadCancelledException('Posting cancelled by user.');
      }
      onStage?.call(stage, uploadProgress: 0);
      final url = await StoryService.uploadMediaWithProgress(
        file,
        isCancelled: isCancelled,
        onProgress: (sent, total) {
          if (total > 0) {
            onStage?.call(stage, uploadProgress: sent / total);
          }
        },
      );
      if (pending.uploadedMedia.contains(url)) return;
      pending = pending.withPublication(
        pending.visibility,
        pending.publicRoute,
        uploadedMedia: [...pending.uploadedMedia, url],
      );
      await _saveRun(pending);
    }

    final temp = await (await getTemporaryDirectory()).createTemp('run-share-');
    try {
      if (pending.uploadedMedia.isEmpty) {
        final image = await renderRunPost(pending, pending.publicRoute);
        final routeFile = await File(
          '${temp.path}/route.png',
        ).writeAsBytes(image);
        await upload(routeFile, RunPostStage.uploadingRoute);
      }

      if (pending.sharePhoto &&
          pending.photoPath != null &&
          pending.uploadedMedia.length < 2) {
        final sourceFile = File(pending.photoPath!);
        if (!await sourceFile.exists()) {
          throw 'Selected selfie file is no longer available on this device.';
        }
        final bytes = await sourceFile.readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: 720);
        try {
          final frame = await codec.getNextFrame();
          try {
            final clean = (await frame.image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            final photoFile = await File(
              '${temp.path}/photo.png',
            ).writeAsBytes(clean.buffer.asUint8List());
            await upload(photoFile, RunPostStage.uploadingSelfie);
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      }

      if (!_active) throw StateError('Your account changed.');
      if (isCancelled?.call() == true) {
        throw UploadCancelledException('Posting cancelled by user.');
      }

      onStage?.call(RunPostStage.publishing);
      final urls = pending.uploadedMedia;
      final story =
          await StoryService.createStory(
            caption: caption,
            imageUrls: urls,
            audience: 'discover',
            idempotencyKey: key,
          ).catchError((Object failure) async {
            if (!_active) throw StateError('Your account changed.');
            if (isCancelled?.call() == true) throw failure;
            onStage?.call(RunPostStage.reconciling);
            final existing = await StoryService.findExistingStory(
              idempotencyKey: key,
              imageUrls: urls,
              caption: caption,
            );
            if (existing == null) throw failure;
            return existing;
          });
      if (!_active) throw StateError('Your account changed.');
      await _saveRun(
        pending.withPublication(
          pending.visibility,
          pending.publicRoute,
          storyId: story.id,
          uploadedMedia: urls,
        ),
      );
      if (_active) {
        ref.read(storyProvider.notifier).insertPublishedPost(story, 'discover');
      }
      onStage?.call(RunPostStage.succeeded);
    } finally {
      for (final name in ['route.png', 'photo.png']) {
        final file = File('${temp.path}/$name');
        if (await file.exists()) await file.delete();
      }
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<void> _openHistory(int day, {List<RecordedRun>? overrideRuns}) async {
    final sourceRuns = overrideRuns ??
        _runs
            .where(
              (run) =>
                  _joined != null && runDayIndex(_joined!, run.started) == day,
            )
            .toList();
    final dayRuns = await Future.wait(sourceRuns.map(_store.hydrateRun));
    final latestHeaders = await _loadHiveHeaders();
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RunPage(
          title: overrideRuns != null ? 'Activity history' : 'Previous runs',
          subtitle: overrideRuns != null
              ? 'Run your way · Recorded runs'
              : 'Day $day · Run your way · Your run collage',
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (dayRuns.isEmpty)
                const RunPanel(
                  child: Text('No activities recorded on this day yet.'),
                ),
              for (final run in dayRuns) ...[
                Builder(
                  builder: (_) {
                    final syncBadge = resolveRunSyncBadge(
                      run,
                      hiveHeader: latestHeaders[run.id],
                    );
                    final isRejected =
                        syncBadge.category ==
                        RunSyncVisualCategory.rejectedOrInvalidated;
                    return RunPanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: RunHeading(
                                  overrideRuns != null
                                      ? _runName(run)
                                      : 'Day $day · ${_runName(run)}',
                                ),
                              ),
                              RunStatusChip(
                                label: syncBadge.label,
                                icon: syncBadge.icon,
                                background: syncBadge.background,
                                foreground: syncBadge.foreground,
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              RunStatusChip(
                                label: run.storyId != null
                                    ? 'Posted to Discover'
                                    : run.visibility ==
                                          RunVisibility.privateOnly
                                    ? 'Private on device'
                                    : 'Pending publication',
                                background: run.storyId != null
                                    ? runMapColor
                                    : run.visibility ==
                                          RunVisibility.privateOnly
                                    ? runSurface
                                    : runWarningSurface,
                                foreground: run.storyId != null
                                    ? runForest
                                    : run.visibility ==
                                          RunVisibility.privateOnly
                                    ? runMuted
                                    : runWarningInk,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            isRejected
                                ? '${_stats(run)} · Excluded from challenge & period totals'
                                : _stats(run),
                            style: TextStyle(
                              color: isRejected ? runErrorInk : runMuted,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (run.photoPath case final photo?) ...[
                            _RunPhoto(photo, height: 170, openOnTap: true),
                            const SizedBox(height: 8),
                          ],
                          if (run.route.any((segment) => segment.length > 1))
                            RunRoutePreview(
                              route: run.publicRoute.isNotEmpty
                                  ? run.publicRoute
                                  : run.route,
                              allowStreetMap: false,
                            ),
                          if (run.storyId == null) ...[
                            const SizedBox(height: 12),
                            RunButton(
                              run.uploadedMedia.isNotEmpty
                                  ? 'Retry failed publication'
                                  : run.photoPath == null
                                  ? 'Add selfie / Share'
                                  : 'Review sharing',
                              () => _review(run),
                              secondary: run.uploadedMedia.isEmpty,
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 14),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openFeed() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) =>
          _RunFeed(days: _runs.where((run) => run.storyId != null).toList()),
    ),
  );

  Widget _dayCell(int day, Map<int, RecordedRun> timeline) {
    final run = timeline[day];
    final canStartToday =
        run == null &&
        day == _day &&
        !_busy &&
        !_progress.complete &&
        day <= _challengeDays;
    return Expanded(
      child: InkWell(
        key: ValueKey('run_challenge_day_$day'),
        onTap: run != null
            ? () => _openHistory(day)
            : canStartToday
            ? _start
            : null,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(2, 6, 2, 4),
          child: Column(
            children: [
              SizedBox(
                width: 44,
                height: 59,
                child: run == null || !_progress.completedDays.contains(day)
                    ? SvgPicture.asset(
                        day == _day
                            ? 'assets/images/currentDay_challenge_icon.svg'
                            : 'assets/images/challenge_missed.svg',
                      )
                    : Stack(
                        alignment: Alignment.topCenter,
                        children: [
                          Positioned(
                            left: 6,
                            right: 6,
                            bottom: 1,
                            child: run.photoPath != null
                                ? _RunPhoto(run.photoPath!, height: 24)
                                : const ClipRRect(
                                    borderRadius: BorderRadius.all(
                                      Radius.circular(4),
                                    ),
                                    child: ColoredBox(
                                      color: runMapColor,
                                      child: SizedBox(
                                        height: 24,
                                        child: Icon(
                                          Icons.route,
                                          color: runForest,
                                          size: 17,
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                          IgnorePointer(
                            child: SvgPicture.string(
                              kChallengeCompletedCharacterSvg,
                              height: 56,
                              width: 32,
                            ),
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: 4),
              Text(
                'Day $day',
                maxLines: 1,
                style: const TextStyle(color: runMuted, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _finishDraftFromRecovery() async {
    final draft = _draft;
    if (draft == null || _busy || !_active) return;
    if (draft.meters < runMinimumSaveMeters) {
      _notice('Not enough GPS distance recorded to save this draft.');
      return;
    }
    setState(() => _busy = true);
    try {
      await _saveRun(draft);
      await _store.saveDraft(null);
      unawaited(_syncPendingRuns(trigger: RunningSyncTrigger.runCompleted));
      if (!_active) return;
      setState(() => _draft = null);
      if (_joined != null) await _offerWidget();
      if (_active) {
        await _review(
          draft,
          promptSelfie: !draft.selfiePromptHandled && draft.photoPath == null,
        );
      }
    } catch (_) {
      if (_active) {
        _notice('Could not save your draft run. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _discardDraftFromRecovery() async {
    final draft = _draft;
    if (draft == null || _busy || !_active) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Permanently discard saved run?'),
        content: Text(
          'This will delete ${runDistance(draft.meters)} recorded in ${runTime(draft.elapsed)} and cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            style: FilledButton.styleFrom(
              backgroundColor: runErrorInk,
              foregroundColor: Colors.white,
            ),
            child: const Text('Discard permanently'),
          ),
        ],
      ),
    );
    if (confirmed != true || !_active) return;
    setState(() => _busy = true);
    try {
      await _store.saveDraft(null);
      if (_active) setState(() => _draft = null);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _draftRecoveryCard(RecordedRun draft) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: RunDraftRecoveryCard(
      draft: draft,
      busy: _busy,
      onResume: _start,
      onFinish: _finishDraftFromRecovery,
      onDiscard: _discardDraftFromRecovery,
    ),
  );

  Widget _syncBanner(RunningSyncStatus status, bool isOnline) {
    if (status.phase == RunningSyncPhase.idle && isOnline) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: RunSyncStatusCard(
        status: status,
        isOffline: !isOnline,
        compact: true,
        onRetry: () =>
            unawaited(_syncPendingRuns(trigger: RunningSyncTrigger.manual)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(walletAccountProvider);
    final coordinator = ref.watch(runningSyncCoordinatorProvider);
    ref.listen(runningSyncCoordinatorProvider.select((value) => value.status),
        (previous, next) {
      if (_loaded && _active && previous?.isSyncing == true &&
          !next.isSyncing && (next.rejectedCount > 0 || next.syncedCount > 0)) {
        unawaited(_refreshHistory());
      }
    });
    final syncStatus = coordinator.status;
    final isOnline = coordinator.isOnline;
    if (account != widget.accountId || !_loaded) {
      return RunPage(
        title: 'Challenge of you',
        headerColor: _runHeroColor,
        child: Center(
          child: account != widget.accountId
              ? const Text('Sign in to view this challenge.')
              : _failed
              ? TextButton(onPressed: _load, child: const Text('Try again'))
              : const CircularProgressIndicator(),
        ),
      );
    }
    final hasChallenge = widget.officialConfig != null && _goalMeters != null;
    final goalMeters = _goalMeters;
    final elapsedDay = _joined == null
        ? 1
        : runDayIndex(_joined!, DateTime.now());
    final expired = hasChallenge && elapsedDay > _challengeDays;
    final progress = _progress;
    final completed = progress.complete;
    final daysDone = progress.completedDays.length;
    final todayDone = hasChallenge && progress.completedDays.contains(elapsedDay);
    final timeline = <int, RecordedRun>{};
    if (_joined != null) {
      for (final run in _runs) {
        final day = runDayIndex(_joined!, run.started);
        if (day >= 1 && day <= _challengeDays) timeline[day] = run;
      }
    }
    final start = _expanded || _day <= 5 ? 1 : 6;
    final rows = _expanded ? 2 : 1;
    final totalChallengeMeters = progress.creditedMeters;
    final totalTargetMeters = goalMeters != null
        ? goalMeters * _challengeDays
        : 0.0;
    final remainingMeters = (totalTargetMeters - totalChallengeMeters)
        .clamp(0, totalTargetMeters)
        .toDouble();
    final heroGoalLabel = goalMeters != null
        ? '${runDistance(goalMeters)} goal'
        : 'Private by default';
    final heroDurationLabel = hasChallenge
        ? '$_challengeDays days'
        : 'GPS tracking';

    final ctaColumn = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_draft != null)
          RunButton('Continue saved run', _busy ? null : _start)
        else if (hasChallenge && (completed || expired))
          RunButton('View running activity', _openFeed, secondary: true)
        else
          RunButton(
            _runs.isEmpty
                ? 'Start your first run'
                : hasChallenge && !todayDone
                ? 'Start Day $_day'
                : 'Start a run',
            _busy ? null : _start,
            key: const ValueKey('run_start_primary_button'),
          ),
        const SizedBox(height: 8),
        Text(
          hasChallenge
              ? (completed || expired
                    ? '$daysDone / $_challengeDays days completed'
                    : todayDone
                    ? '$daysDone / $_challengeDays days · Daily goal met'
                    : '$daysDone / $_challengeDays days · ${runDistance(goalMeters ?? 0)} goal')
              : _runs.isEmpty
              ? 'No active challenge required · Saves to your activity history'
              : '${progress.totalRuns} recorded ${progress.totalRuns == 1 ? 'run' : 'runs'} · ${runDistance(progress.totalMeters)} total',
          style: const TextStyle(fontSize: 12, color: runMuted),
        ),
      ],
    );

    Future<void> openRunningSupport() => CustomerSupportNavigator.openFromRunningSessionSelection(
      context,
      ref,
      sessions: _runs
          .map(
            (r) => (
              id: r.id,
              label: '${(r.meters / 1000).toStringAsFixed(2)} km run (${r.elapsed.inMinutes}m)',
              subtitle: '${r.started.toLocal().toString().split('.').first}${r.rejected ? ' · Flagged' : ''}',
            ),
          )
          .toList(growable: false),
      challengeId: hasChallenge && _joined != null
          ? (widget.officialConfig?.challengeId ?? localRunChallengeCard.id)
          : null,
      status: hasChallenge
          ? (completed ? 'COMPLETED' : (expired ? 'EXPIRED' : (_joined != null ? 'ACTIVE' : 'GENERAL_RUN')))
          : 'GENERAL_RUN',
    );

    final scrollBody = ListView(
      padding: EdgeInsets.only(bottom: widget.bottomPadding),
      children: [
        RunOverviewHero(
          title: 'Run your way',
          description: hasChallenge && goalMeters != null
              ? 'Run ${runDistance(goalMeters)} daily for $_challengeDays days.'
              : 'Track outdoor runs with GPS. Syncs privately to your activity history.',
          durationLabel: heroDurationLabel,
          goalLabel: heroGoalLabel,
        ),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: widget.embeddedInKlik ? 4 : 20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 16),
              if (widget.embeddedInKlik) ...[
                RunPanel(padding: 14, child: ctaColumn),
                const SizedBox(height: 14),
              ],
              RunProductOfferCard(
                fallbackEyebrow: hasChallenge
                    ? 'RUNNING CHALLENGE'
                    : 'OUTDOOR RUNNING',
                fallbackTitle: hasChallenge
                    ? 'Official running challenge'
                    : 'General running activity',
                fallbackSubtitle: hasChallenge
                    ? 'Challenge progress and rewards are verified by UCGE after server validation.'
                    : 'Record runs anytime — even offline or without an active challenge. Eligible UCGE challenges reconcile automatically after server verification.',
                offer: null,
              ),
              if (_draft case final draft?) _draftRecoveryCard(draft),
              _syncBanner(syncStatus, isOnline),
              const SizedBox(height: 18),
              if (hasChallenge) ...[
                const RunHeading('Your running timeline'),
                const SizedBox(height: 7),
                Text(
                  timeline.isEmpty
                      ? 'Saved runs and photos appear here.'
                      : 'Tap a recorded day to open its runs and photos.',
                ),
                const SizedBox(height: 13),
                RunPanel(
                  padding: 10,
                  child: Column(
                    children: [
                      for (var row = 0; row < rows; row++)
                        Row(
                          children: [
                            for (var col = 0; col < 5; col++)
                              _dayCell(start + row * 5 + col, timeline),
                          ],
                        ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: IconButton(
                          tooltip: _expanded
                              ? 'Collapse timeline'
                              : 'Expand timeline',
                          icon: Icon(
                            _expanded ? Icons.expand_less : Icons.expand_more,
                          ),
                          onPressed: () =>
                              setState(() => _expanded = !_expanded),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                RunChallengeStatusCard(
                  completedDistanceLabel: runDistance(totalChallengeMeters),
                  targetDistanceLabel: runDistance(totalTargetMeters),
                  currentDay: _day,
                  totalDays: _challengeDays,
                  completedSegments: daysDone,
                  remainingLabel: remainingMeters <= 0
                      ? 'Target reached'
                      : '${runDistance(remainingMeters)} to go',
                ),
                if (completed || expired) ...[
                  const SizedBox(height: 16),
                  RunPanel(
                    color: runMapColor,
                    child: RunHeading(
                      completed
                          ? 'Challenge complete'
                          : 'Your $_challengeDays-day challenge has ended',
                    ),
                  ),
                ],
                const SizedBox(height: 18),
              ],
              RunHistorySection(
                runs: _runs,
                hiveHeaders: _hiveHeaders,
                now: widget.now,
                onSelectRun: (run) => _openHistory(0, overrideRuns: [run]),
              ),
              const SizedBox(height: 9),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Location privacy settings'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openPrivacy,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Your running tribe'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openFeed,
              ),
              if (widget.embeddedInKlik)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Running & challenge support'),
                  trailing: const Icon(Icons.help_outline_rounded, size: 20),
                  onTap: () => unawaited(openRunningSupport()),
                ),
            ],
          ),
        ),
      ],
    );

    if (widget.embeddedInKlik) {
      return Material(color: runSurface, child: scrollBody);
    }

    return RunPage(
      title: hasChallenge ? 'Challenge of you' : 'Run your way',
      headerColor: _runHeroColor,
      actions: [
        IconButton(
          tooltip: 'Running challenge support',
          onPressed: () => unawaited(openRunningSupport()),
          icon: const Icon(Icons.help_outline_rounded, size: 21),
        ),
      ],
      bottom: ctaColumn,
      child: scrollBody,
    );
  }
}

String _runName(RecordedRun run) =>
    run.started.hour < 12 ? 'Morning run' : 'Afternoon run';
String _stats(RecordedRun run) =>
    '${runDistance(run.meters)} · ${runTime(run.elapsed)} · ${runPace(run.meters, run.elapsed)}';

void _openRunFullScreenImage(
  BuildContext context, {
  required String title,
  required Widget image,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(title),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: SafeArea(
        child: InteractiveViewer(
          maxScale: 4,
          child: Center(child: image),
        ),
      ),
    ),
  ),
);

class _RunPhoto extends StatelessWidget {
  const _RunPhoto(this.path, {required this.height, this.openOnTap = false});
  final String path;
  final double height;
  final bool openOnTap;
  @override
  Widget build(BuildContext context) {
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(height < 30 ? 4 : 12),
      child: Image.file(
        File(path),
        height: height,
        width: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => SizedBox(
          height: height,
          child: const ColoredBox(
            color: runMapColor,
            child: Center(child: Icon(Icons.image_not_supported_outlined)),
          ),
        ),
      ),
    );
    if (!openOnTap) return image;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _openRunFullScreenImage(
        context,
        title: 'Run photo',
        image: Image.file(
          File(path),
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => const Icon(
            Icons.image_not_supported_outlined,
            color: Colors.white,
          ),
        ),
      ),
      child: image,
    );
  }
}

class _ReadyPage extends ConsumerStatefulWidget {
  const _ReadyPage({
    required this.day,
    required this.totalDays,
    required this.hasChallenge,
    required this.recover,
    this.draft,
    required this.startsChallenge,
    required this.hideMap,
    required this.autoPause,
    required this.onToggleAutoPause,
    required this.destination,
    required this.zones,
    required this.onDestination,
    required this.onPrivacy,
  });
  final int day;
  final int totalDays;
  final bool hasChallenge;
  final bool recover;
  final RecordedRun? draft;
  final bool startsChallenge;
  final bool Function() hideMap;
  final bool Function() autoPause;
  final Future<void> Function(bool) onToggleAutoPause;
  final RunPlace? Function() destination;
  final List<RunPrivacyZone> Function() zones;
  final Future<void> Function() onDestination;
  final Future<void> Function() onPrivacy;

  @override
  ConsumerState<_ReadyPage> createState() => _ReadyPageState();
}

class _ReadyPageState extends ConsumerState<_ReadyPage>
    with WidgetsBindingObserver {
  RunLocationStatus? _status;
  bool _requested = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) unawaited(_check());
  }

  Future<void> _check() async {
    final status = await checkRunLocation();
    if (mounted) setState(() => _status = status);
  }

  Future<void> _start({required bool startWhenReady}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      var result = await checkRunLocation();
      if (result == RunLocationStatus.denied && !_requested) {
        _requested = true;
        await Geolocator.requestPermission();
        result = await checkRunLocation();
      }
      if (!mounted) return;
      setState(() => _status = result);
      if (result == RunLocationStatus.ready) {
        if (startWhenReady) Navigator.pop(context, true);
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => _RunPermissionPage(status: result)),
      );
      await _check();
    } catch (_) {
      if (mounted) setState(() => _status = RunLocationStatus.unavailable);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save the selected location.'),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final destination = widget.destination();
    final zones = widget.zones();
    final status = _status;
    final ready = status == RunLocationStatus.ready;
    final isOnline = ref.watch(
      runningSyncCoordinatorProvider.select((c) => c.isOnline),
    );
    final (
      statusLabel,
      statusSub,
      statusBg,
      statusFg,
      statusIcon,
    ) = switch (status) {
      null => (
        'Checking location access…',
        'Verifying GPS and precision settings.',
        runInfoSurface,
        runInfoInk,
        Icons.gps_not_fixed,
      ),
      RunLocationStatus.ready => (
        'GPS ready',
        'Precise location enabled for accurate distance.',
        runMapColor,
        runForest,
        Icons.check_circle_outline,
      ),
      RunLocationStatus.disabled => (
        'Location services are off · Tap to enable',
        'Turn on device GPS to record your run.',
        runErrorSurface,
        runErrorInk,
        Icons.location_off_outlined,
      ),
      RunLocationStatus.approximate => (
        'Precise location needed · Tap to enable',
        'Approximate location cannot measure running distance.',
        runWarningSurface,
        runWarningInk,
        Icons.gps_fixed,
      ),
      RunLocationStatus.unavailable => (
        'Location unavailable · Tap to retry',
        'Could not read location status. Check device GPS.',
        runErrorSurface,
        runErrorInk,
        Icons.warning_amber_rounded,
      ),
      _ => (
        'Location permission needed · Tap to enable',
        'Allow location access to start recording.',
        runWarningSurface,
        runWarningInk,
        Icons.gps_fixed,
      ),
    };
    final previewZone = zones.isEmpty ? null : zones.first;
    final hasPreview = destination != null || previewZone != null;
    return RunPage(
      title: 'Ready to run',
      subtitle: widget.hasChallenge
          ? 'Day ${widget.day} of ${widget.totalDays} · Run your way'
          : 'General activity · Run your way',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RunButton(
            ready
                ? widget.recover
                      ? 'Resume saved run'
                      : 'Start run'
                : status == RunLocationStatus.unavailable
                ? 'Retry location'
                : 'Enable location',
            _busy || status == null
                ? null
                : () => _start(startWhenReady: ready),
            key: const ValueKey('run_ready_primary_button'),
          ),
          const SizedBox(height: 8),
          Text(
            ready
                ? 'Location tracking starts when you tap ${widget.recover ? 'Resume saved run' : 'Start run'}.'
                : 'Location access is required before GPS recording can begin.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: runMuted, fontSize: 12),
          ),
        ],
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(13),
            onTap: ready || _busy || status == null
                ? null
                : () => _start(startWhenReady: false),
            child: RunBanner(
              title: statusLabel,
              subtitle: statusSub,
              icon: statusIcon,
              background: statusBg,
              foreground: statusFg,
            ),
          ),
          if (widget.recover && widget.draft != null) ...[
            const SizedBox(height: 12),
            RunBanner(
              title: 'Resuming saved session',
              subtitle:
                  '${runDistance(widget.draft!.meters)} · ${runTime(widget.draft!.elapsed)} recorded. Continuing preserves your existing run.',
              icon: Icons.restore_outlined,
              background: runWarningSurface,
              foreground: runWarningInk,
            ),
          ],
          if (!isOnline) ...[
            const SizedBox(height: 12),
            const RunBanner(
              title: 'Offline recording ready',
              subtitle:
                  'Internet is not required. Your run saves on this device and syncs when connected.',
              icon: Icons.cloud_off_outlined,
              background: runInfoSurface,
              foreground: runInfoInk,
            ),
          ],
          const SizedBox(height: 12),
          RunPanel(
            padding: 14,
            child: InkWell(
              onTap: () => _edit(widget.onDestination),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'YOUR DESTINATION',
                          style: TextStyle(
                            color: runMuted,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          destination?.name ?? 'Optional destination',
                          style: const TextStyle(
                            color: runInk,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          destination == null
                              ? 'Tap to set a destination geofence'
                              : '150 m geofence · Alert on entry · Edit',
                          style: const TextStyle(
                            color: runForest,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: runMuted),
                ],
              ),
            ),
          ),
          if (hasPreview) ...[
            const SizedBox(height: 12),
            RunRoutePreview(place: destination, zone: previewZone, height: 152),
          ],
          const SizedBox(height: 12),
          RunPanel(
            padding: 14,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  zones.isEmpty
                      ? 'No privacy zones configured'
                      : zones.length == 1
                      ? '${zones.first.place.name} privacy zone is active'
                      : '${zones.length} privacy zones are active',
                  style: const TextStyle(
                    color: runInk,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.hideMap()
                      ? 'Map hidden by default when sharing.'
                      : zones.isEmpty
                      ? 'Add a home or office zone to trim route endpoints before sharing.'
                      : 'Route start and end inside your privacy zones are trimmed automatically.',
                  style: const TextStyle(color: runMuted, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => _edit(widget.onPrivacy),
              style: TextButton.styleFrom(
                foregroundColor: runForest,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                minimumSize: const Size(48, 40),
                textStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Location privacy settings ›'),
            ),
          ),
          const SizedBox(height: 8),
          RunPanel(
            padding: 14,
            child: SwitchListTile(
              key: const ValueKey('run_ready_auto_pause_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Auto-pause when stopped',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              subtitle: const Text(
                'Off by default. Pauses the clock automatically when you stop moving. Manual pause always stays paused until you tap Resume.',
                style: TextStyle(color: runMuted, fontSize: 12),
              ),
              value: widget.autoPause(),
              onChanged: _busy
                  ? null
                  : (value) => _edit(() => widget.onToggleAutoPause(value)),
            ),
          ),
        ],
      ),
    );
  }
}

class _RunPermissionPage extends StatelessWidget {
  const _RunPermissionPage({required this.status});
  final RunLocationStatus status;

  @override
  Widget build(BuildContext context) {
    final serviceOff = status == RunLocationStatus.disabled;
    final canAskPrecise =
        status == RunLocationStatus.approximate &&
        Theme.of(context).platform == TargetPlatform.iOS;
    return RunPage(
      title: serviceOff
          ? 'Turn on location services'
          : 'Enable precise location',
      subtitle: 'Location required to track your run',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RunButton(
            serviceOff ? 'Open location settings' : 'Open app settings',
            () async {
              if (serviceOff) {
                await Geolocator.openLocationSettings();
              } else {
                await Geolocator.openAppSettings();
              }
            },
          ),
          if (canAskPrecise)
            TextButton(
              onPressed: () async {
                try {
                  final accuracy =
                      await Geolocator.requestTemporaryFullAccuracy(
                        purposeKey: 'RunTracking',
                      );
                  if (context.mounted &&
                      accuracy == LocationAccuracyStatus.precise)
                    Navigator.pop(context);
                } catch (_) {
                  if (context.mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Enable precise location in app settings.',
                        ),
                      ),
                    );
                }
              },
              child: const Text('Try temporary precise location instead'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Check location again'),
          ),
        ],
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        children: [
          RunPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const RunHeading('A more accurate run', size: 24),
                const SizedBox(height: 8),
                Text(
                  serviceOff
                      ? 'Turn on device Location Services so GPS can track your run distance and destination.'
                      : 'Enable precise location to measure your distance and detect your destination.',
                  style: const TextStyle(color: runMuted, fontSize: 13),
                ),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    height: 112,
                    width: double.infinity,
                    child: CustomPaint(painter: _PrecisionDiagramPainter()),
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Your privacy zones stay protected.',
                  style: TextStyle(
                    color: runForest,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          RunPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RunHeading(
                  serviceOff
                      ? '1  Open Location Services'
                      : '1  Open location permissions',
                  size: 16,
                ),
                const SizedBox(height: 6),
                Text(
                  serviceOff
                      ? 'Open device settings and switch Location Services on.'
                      : 'In app settings, choose Location on iOS or Permissions → Location on Android.',
                  style: const TextStyle(color: runMuted, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          RunPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RunHeading(
                  serviceOff
                      ? '2  Return to run setup'
                      : '2  Turn on Location & Precise',
                  size: 16,
                ),
                const SizedBox(height: 6),
                Text(
                  serviceOff
                      ? 'Come back to Ready to run to verify GPS readiness.'
                      : 'Choose While Using the App (or Allow all the time), then switch Precise location on.',
                  style: const TextStyle(color: runMuted, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Return to run setup after enabling location.',
            style: TextStyle(
              color: runForest,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _PrecisionDiagramPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = runMapColor);
    final roadPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.7)
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(0, size.height * 0.35),
      Offset(size.width, size.height * 0.25),
      roadPaint,
    );
    canvas.drawLine(
      Offset(0, size.height * 0.78),
      Offset(size.width, size.height * 0.65),
      roadPaint,
    );
    canvas.drawLine(
      Offset(size.width * 0.28, 0),
      Offset(size.width * 0.22, size.height),
      roadPaint,
    );
    canvas.drawLine(
      Offset(size.width * 0.74, 0),
      Offset(size.width * 0.80, size.height),
      roadPaint,
    );
    final center = Offset(size.width * 0.48, size.height * 0.52);
    canvas.drawCircle(center, 34, Paint()..color = runGreen);
    canvas.drawCircle(
      center,
      34,
      Paint()
        ..color = runForest
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawCircle(
      Offset(center.dx - 11, center.dy + 6),
      4,
      Paint()..color = runInk,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PrivacyPage extends StatefulWidget {
  const _PrivacyPage({
    required this.zones,
    required this.hideMap,
    required this.onToggle,
    required this.onRemove,
    required this.onAdd,
  });
  final List<RunPrivacyZone> Function() zones;
  final bool Function() hideMap;
  final Future<void> Function(bool) onToggle;
  final Future<void> Function(RunPrivacyZone) onRemove;
  final Future<void> Function() onAdd;

  @override
  State<_PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<_PrivacyPage> {
  bool _saving = false;

  Future<void> _update(Future<void> Function() work) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await work();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Privacy settings could not be saved.')),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final zones = widget.zones();
    return RunPage(
      title: 'Location privacy',
      subtitle: 'You choose what others see',
      bottom: RunButton(
        '+ Add privacy zone address',
        _saving ? null : () => _update(widget.onAdd),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        children: [
          RunPanel(
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Hide map completely'),
              subtitle: const Text(
                'Use a stats-only card by default. Distance, time and pace will still be visible.',
              ),
              value: widget.hideMap(),
              onChanged: _saving
                  ? null
                  : (value) => _update(() => widget.onToggle(value)),
            ),
          ),
          const SizedBox(height: 18),
          const RunHeading('Saved privacy zones'),
          const SizedBox(height: 12),
          if (zones.isEmpty)
            const RunPanel(
              child: Text('Add a sensitive place such as Home or Office.'),
            ),
          for (final zone in zones) ...[
            RunPanel(
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${zone.place.name} · ${zone.radius} m hidden radius',
                ),
                subtitle: const Text('Randomized offset active'),
                trailing: IconButton(
                  tooltip: 'Remove zone',
                  icon: const Icon(Icons.close),
                  onPressed: _saving
                      ? null
                      : () => _update(() => widget.onRemove(zone)),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (zones.isNotEmpty) ...[
            RunRoutePreview(zone: zones.last),
            const SizedBox(height: 12),
            const Text(
              'The circle is offset from the address. Protected points are removed before sharing.',
              style: TextStyle(color: runMuted),
            ),
          ],
        ],
      ),
    );
  }
}

class _RunPlacePicker extends StatefulWidget {
  const _RunPlacePicker({required this.addresses, required this.zone});
  final DeliveryAddressRepository addresses;
  final bool zone;
  @override
  State<_RunPlacePicker> createState() => _RunPlacePickerState();
}

class _RunPlacePickerState extends State<_RunPlacePicker> {
  final _text = TextEditingController();
  late final _addresses = widget.addresses.load();
  RunPlace? _place;
  int _radius = 500;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _resolve(String search, {String? label}) async {
    if (search.trim().isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _place = null;
    });
    try {
      final matches = await Geocoding().locationFromAddress(search.trim());
      if (matches.length != 1) {
        if (mounted)
          setState(
            () => _error = 'Use a more specific address and include the city.',
          );
        return;
      }
      final fix = matches.single;
      if (mounted)
        setState(
          () => _place = RunPlace(
            name: label ?? search.trim(),
            coordinate: RunCoordinate(fix.latitude, fix.longitude),
          ),
        );
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not find that address.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _select(DeliveryAddress address) {
    final place = address.place;
    final label = address.type.label;
    if (place.latitude == null || place.longitude == null) {
      unawaited(_resolve(address.formattedDisplay, label: label));
    } else {
      setState(() {
        _place = RunPlace(
          name: label,
          coordinate: RunCoordinate(place.latitude!, place.longitude!),
        );
        _error = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _place;
    return RunPage(
      title: widget.zone ? 'Add privacy zone' : 'Choose a destination',
      subtitle: 'Saved places',
      bottom: RunButton(
        'Save place',
        selected == null || _busy
            ? null
            : () {
                Navigator.pop(context, (
                  place: selected,
                  radius: widget.zone ? _radius : 150,
                ));
              },
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        children: [
          const RunHeading('Choose a saved place'),
          const SizedBox(height: 10),
          FutureBuilder<DeliveryAddressBook>(
            future: _addresses,
            builder: (_, snapshot) {
              final items =
                  snapshot.data?.addresses ?? const <DeliveryAddress>[];
              if (snapshot.connectionState == ConnectionState.waiting)
                return const LinearProgressIndicator();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (items.isEmpty)
                    const Text('Enter an address to add a place.'),
                  for (final address in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: RunPanel(
                        padding: 4,
                        child: ListTile(
                          title: Text(address.type.label),
                          subtitle: Text(address.shortSummary),
                          onTap: _busy ? null : () => _select(address),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            decoration: const InputDecoration(
              labelText: 'Address and city',
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(),
            ),
            onSubmitted: _resolve,
          ),
          TextButton(
            onPressed: _busy ? null : () => _resolve(_text.text),
            child: const Text('Find address'),
          ),
          if (selected != null)
            RunPanel(
              color: runMapColor,
              child: Text('Selected · ${selected.name}'),
            ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(error),
            ),
          if (widget.zone) ...[
            const SizedBox(height: 15),
            const RunHeading('Choose radius'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final radius in [200, 300, 500, 1000])
                  ChoiceChip(
                    label: Text('$radius m'),
                    selected: _radius == radius,
                    onSelected: (_) => setState(() => _radius = radius),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

Widget _runStatsPanel(RecordedRun run) => RunPanel(
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const RunHeading('Run summary'),
      const SizedBox(height: 12),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: RunMetric(runDistance(run.meters), 'Distance')),
          Expanded(child: RunMetric(runTime(run.elapsed), 'Duration')),
          Expanded(
            child: RunMetric(runPace(run.meters, run.elapsed), 'Avg. pace'),
          ),
        ],
      ),
    ],
  ),
);

class _RunPhotoReview extends StatefulWidget {
  const _RunPhotoReview({required this.run, this.cameraPicker});
  final RecordedRun run;
  final Future<XFile?> Function()? cameraPicker;
  @override
  State<_RunPhotoReview> createState() => _RunPhotoReviewState();
}

class _RunPhotoReviewState extends State<_RunPhotoReview> {
  XFile? _photo;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _capture());
  }

  Future<void> _capture() async {
    if (!mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final photo = widget.cameraPicker != null
          ? await widget.cameraPicker!()
          : await ImagePicker().pickImage(
              source: ImageSource.camera,
              preferredCameraDevice: CameraDevice.front,
              maxWidth: 1600,
              imageQuality: 85,
            );
      if (!mounted) return;
      if (photo == null) {
        setState(() {
          _error = _photo == null ? 'Camera cancelled. Your run is still saved.' : null;
        });
        return;
      }
      final capturedFile = File(photo.path);
      if (!await capturedFile.exists() || await capturedFile.length() <= 0) {
        if (mounted) {
          setState(
            () => _error =
                'Captured selfie file could not be read. Tap Retake to try again.',
          );
        }
        return;
      }
      if (mounted) setState(() => _photo = photo);
    } on PlatformException catch (e) {
      if (!mounted) return;
      final code = e.code.toLowerCase();
      final msg =
          code.contains('denied') || code.contains('permission')
              ? 'Camera permission is denied. Enable camera access in settings or continue without a selfie.'
              : 'Camera hardware is unavailable right now. Your run remains saved.';
      setState(() => _error = msg);
    } catch (_) {
      if (mounted)
        setState(
          () => _error =
              'Camera permission or hardware is unavailable. Check app permissions and try again.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photo = _photo;
    return RunPage(
      title: 'Review your run photo',
      subtitle: 'Run your way',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RunButton(
            photo == null ? 'Take a photo' : 'Use this photo',
            _busy
                ? null
                : photo == null
                ? _capture
                : () => Navigator.pop(context, photo),
          ),
          if (photo != null) ...[
            const SizedBox(height: 8),
            RunButton('Retake photo', _busy ? null : _capture, secondary: true),
          ],
        ],
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        children: [
          if (photo != null) ...[
            _RunPhoto(photo.path, height: 300),
            const SizedBox(height: 16),
          ],
          _runStatsPanel(widget.run),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(error),
            ),
        ],
      ),
    );
  }
}

class _RunSharePage extends ConsumerStatefulWidget {
  const _RunSharePage({
    required this.run,
    required this.completedDays,
    required this.zones,
    required this.hideByDefault,
    this.promptSelfie = false,
    this.onSelfiePromptSettled,
    required this.onPhoto,
    required this.onPost,
  });
  final RecordedRun run;
  final int completedDays;
  final List<RunPrivacyZone> zones;
  final bool hideByDefault;
  final bool promptSelfie;
  final Future<RecordedRun> Function(RecordedRun)? onSelfiePromptSettled;
  final Future<RecordedRun?> Function(RecordedRun) onPhoto;
  final Future<void> Function(
    RecordedRun,
    RunVisibility,
    List<List<RunCoordinate>>, {
    bool includePhoto,
    void Function(RunPostStage stage, {double? uploadProgress})? onStage,
    bool Function()? isCancelled,
  })
  onPost;

  @override
  ConsumerState<_RunSharePage> createState() => _RunSharePageState();
}

class _RunSharePageState extends ConsumerState<_RunSharePage> {
  late var _run = widget.run;
  late final _trimmed = publicRunRoute(_run.route, widget.zones);
  late RunShareOption _option = _initialOption();
  late var _locked = _run.visibility != RunVisibility.privateOnly;
  bool _busy = false;
  bool _cancelled = false;
  RunPostStage _stage = RunPostStage.idle;
  double? _uploadProgress;
  String? _error;
  late bool _showMapGeography = !widget.hideByDefault;

  RunShareOption _initialOption() {
    final hasPhoto =
        _run.photoPath != null &&
        (_run.visibility == RunVisibility.privateOnly || _run.sharePhoto);
    if (_run.visibility == RunVisibility.statsOnly) {
      return hasPhoto
          ? RunShareOption.statsAndSelfie
          : RunShareOption.statsOnly;
    }
    if (_run.visibility == RunVisibility.standard) {
      return hasPhoto
          ? RunShareOption.statsSelfieAndRoute
          : RunShareOption.statsAndRoute;
    }
    // Private by default: never auto-select public sharing.
    return RunShareOption.privateOnly;
  }

  @override
  void initState() {
    super.initState();
    if (widget.promptSelfie &&
        _run.photoPath == null &&
        !_run.selfiePromptHandled &&
        !_locked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_promptForSelfie());
      });
    }
  }

  Future<void> _promptForSelfie() async {
    final settled = await widget.onSelfiePromptSettled?.call(_run);
    if (settled != null && mounted) {
      setState(() => _run = settled);
    }
    if (!mounted) return;
    final wantsSelfie = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (sheet) => RunSelfiePromptSheet(
        run: _run,
        onTakeSelfie: () => Navigator.pop(sheet, true),
        onSkip: () => Navigator.pop(sheet, false),
      ),
    );
    if (wantsSelfie == true && mounted) {
      await _addPhoto();
    }
  }

  String _formatRunDate(DateTime date) {
    final local = date.toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final hour = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '${local.day} ${months[local.month - 1]} ${local.year} · $hour:$min';
  }

  String _averageSpeed(double meters, Duration elapsed) {
    if (meters < 20 || elapsed <= Duration.zero) return '— km/h';
    final hours = elapsed.inMilliseconds / 3600000;
    if (hours <= 0) return '— km/h';
    return '${((meters / 1000) / hours).toStringAsFixed(1)} km/h';
  }

  Future<void> _addPhoto() async {
    if (_busy || _locked) return;
    try {
      final updated = await widget.onPhoto(_run);
      if (updated != null && mounted) {
        setState(() {
          _run = updated;
          if (_option == RunShareOption.statsOnly) {
            _option = RunShareOption.statsAndSelfie;
          } else if (_option == RunShareOption.statsAndRoute) {
            _option = RunShareOption.statsSelfieAndRoute;
          }
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save the selfie.');
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    final visibility = _option.visibility;
    if (visibility == RunVisibility.privateOnly) return;
    setState(() {
      _busy = true;
      _cancelled = false;
      _stage = RunPostStage.preparing;
      _uploadProgress = null;
      _error = null;
    });
    try {
      await widget.onPost(
        _run,
        visibility,
        _trimmed,
        includePhoto: _option.includePhoto,
        isCancelled: () => _cancelled || !mounted,
        onStage: (stage, {uploadProgress}) {
          if (!mounted) return;
          setState(() {
            _stage = stage;
            _uploadProgress = uploadProgress;
          });
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Run posted to Discover.')));
      Navigator.pop(context);
    } on UploadCancelledException {
      if (mounted) {
        setState(() {
          _locked = true;
          _stage = RunPostStage.idle;
          _uploadProgress = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _locked = visibility != RunVisibility.privateOnly;
          _stage = RunPostStage.failed;
          _uploadProgress = null;
          _error = error.toString();
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final route = _run.visibility != RunVisibility.privateOnly
        ? _run.publicRoute
        : _trimmed;
    final coordinator = ref.watch(runningSyncCoordinatorProvider);
    final hasSelfie = _run.photoPath != null;
    final routeAvailable =
        route.isNotEmpty || (_locked && _option.includeRoute);

    return RunPage(
      title: 'Nice run!',
      subtitle: '${_formatRunDate(_run.started)} · Run your way',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_option != RunShareOption.privateOnly) ...[
            RunButton(
              _busy
                  ? _stage.label
                  : _locked
                  ? 'Retry Posting'
                  : 'Post to Discover',
              _busy ? null : _submit,
              key: const ValueKey('run_share_post_button'),
            ),
            const SizedBox(height: 8),
          ],
          RunButton(
            _option == RunShareOption.privateOnly
                ? 'Save privately & Done'
                : 'Save and Exit',
            _busy ? null : () => Navigator.pop(context),
            key: const ValueKey('run_share_done_button'),
            secondary: _option != RunShareOption.privateOnly,
          ),
        ],
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        children: [
          RunPanel(
            color: runGreen,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      RunHeading(
                        runDistance(_run.meters),
                        size: 30,
                        tabular: true,
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${runTime(_run.elapsed)} duration · ${runPace(_run.meters, _run.elapsed)} avg pace',
                        style: const TextStyle(
                          fontSize: 13,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${_averageSpeed(_run.meters, _run.elapsed)} avg speed',
                        style: const TextStyle(
                          fontSize: 12,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (widget.completedDays > 0) ...[
                        const SizedBox(height: 8),
                        Text(
                          '${widget.completedDays} / 10 days recorded',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                SvgPicture.asset(runMonsterSvg, width: 64, height: 64),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_stage != RunPostStage.idle) ...[
            RunPostProgressCard(
              stage: _stage,
              uploadProgress: _uploadProgress,
              errorMessage: _error,
              onCancel: _busy ? () => setState(() => _cancelled = true) : null,
              onRetry: _busy ? null : _submit,
              onSaveAndExit: _busy ? null : () => Navigator.pop(context),
            ),
            const SizedBox(height: 12),
          ],
          RunSyncStatusCard(
            status: coordinator.status,
            isOffline: !coordinator.isOnline,
            onRetry: () => unawaited(
              ref
                  .read(runningSyncCoordinatorProvider)
                  .syncNow(
                    trigger: RunningSyncTrigger.manual,
                    force: true,
                    bypassNetworkBackoff: true,
                  ),
            ),
          ),
          const SizedBox(height: 14),
          RunPostPreviewCard(
            run: _run,
            trimmedRoute: route,
            option: _option,
            dateLabel: _formatRunDate(_run.started),
            audienceLabel: 'Discover',
            showMapGeography: _showMapGeography,
          ),
          if (_option.includeRoute && route.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () =>
                    setState(() => _showMapGeography = !_showMapGeography),
                icon: Icon(
                  _showMapGeography
                      ? Icons.layers_clear_outlined
                      : Icons.map_outlined,
                  size: 16,
                  color: runForest,
                ),
                label: Text(
                  _showMapGeography ? 'Line only' : 'Show map',
                  style: const TextStyle(
                    color: runForest,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 14),
          const RunHeading('Sharing preferences'),
          const SizedBox(height: 8),
          _choice(
            RunShareOption.statsOnly,
            'Statistics only',
            'Share distance, time and pace without map or selfie',
          ),
          _choice(
            RunShareOption.statsAndRoute,
            'Statistics & privacy-trimmed route',
            route.isEmpty
                ? 'No shareable route remains'
                : 'Privacy zones trimmed · No selfie',
            available: routeAvailable,
          ),
          if (hasSelfie) ...[
            _choice(
              RunShareOption.statsAndSelfie,
              'Statistics & selfie (map hidden)',
              'Share your selfie and stats without exposing the route',
            ),
            _choice(
              RunShareOption.statsSelfieAndRoute,
              'Statistics, selfie & privacy-trimmed route',
              route.isEmpty
                  ? 'No shareable route remains'
                  : 'Privacy zones trimmed · Selfie included',
              available: routeAvailable,
            ),
          ],
          _choice(
            RunShareOption.privateOnly,
            'Private only',
            'Saved on your device · Not published to Discover',
          ),
          if (!_locked && !_busy)
            TextButton.icon(
              key: const ValueKey('run_share_add_selfie_button'),
              onPressed: _addPhoto,
              icon: const Icon(Icons.camera_alt_outlined, size: 18),
              label: Text(hasSelfie ? 'Retake / Replace selfie' : 'Add selfie'),
            ),
        ],
      ),
    );
  }

  Widget _choice(
    RunShareOption value,
    String title,
    String subtitle, {
    bool available = true,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: RunPanel(
      color: _option == value ? runMapColor : Colors.white,
      padding: 2,
      child: ListTile(
        enabled: available,
        leading: Icon(
          _option == value
              ? Icons.radio_button_checked
              : Icons.radio_button_off,
          size: 20,
          color: runForest,
        ),
        selected: _option == value,
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
        onTap: !available || _busy || _locked
            ? null
            : () => setState(() => _option = value),
      ),
    ),
  );
}

class _RunFeed extends ConsumerStatefulWidget {
  const _RunFeed({required this.days});
  final List<RecordedRun> days;

  @override
  ConsumerState<_RunFeed> createState() => _RunFeedState();
}

class _RunFeedState extends ConsumerState<_RunFeed> {
  bool _own = true;

  @override
  void initState() {
    super.initState();
    unawaited(ref.read(storyProvider.notifier).initIfNeeded());
  }

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(storyProvider);
    final stories = feed.friendsPosts.where((story) {
      final caption = story.caption.toLowerCase();
      return caption.contains('#runyourway');
    }).toList();
    return RunPage(
      title: 'Your running tribe',
      subtitle: 'Activity feed',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
        children: [
          Row(
            children: [
              Expanded(
                child: RunButton(
                  'Following',
                  () => setState(() => _own = false),
                  secondary: _own,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: RunButton(
                  'Your activity',
                  () => setState(() => _own = true),
                  secondary: !_own,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_own && widget.days.isEmpty)
            const RunPanel(child: Text('Your posted runs will appear here.')),
          if (!_own && stories.isEmpty)
            RunPanel(
              child: Text(feed.isLoading
                  ? 'Loading running posts…'
                  : feed.friendsLoadFailed || feed.visibilityError != null
                  ? 'Could not load running posts. Reopen to retry.'
                  : 'No Run your way posts from people you follow yet.'),
            ),
          if (_own)
            for (final run in widget.days.reversed)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: RunPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      RunHeading('You · ${_runName(run)}', size: 16),
                      const SizedBox(height: 8),
                      Text(_stats(run)),
                      const SizedBox(height: 10),
                      if (run.publicRoute.isNotEmpty)
                        RunRoutePreview(route: run.publicRoute, height: 140)
                      else
                        const RunPanel(
                          color: runMapColor,
                          child: Text('Route hidden for privacy'),
                        ),
                      if (run.visibility == RunVisibility.standard &&
                          run.photoPath != null) ...[
                        const SizedBox(height: 10),
                        _RunPhoto(run.photoPath!, height: 140, openOnTap: true),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        run.publicRoute.isNotEmpty
                            ? 'Privacy zones applied · #RunYourWay'
                            : '#RunYourWay',
                        style: const TextStyle(color: runForest, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              )
          else
            for (final story in stories)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: RunPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      RunHeading(story.authorName, size: 16),
                      const SizedBox(height: 6),
                      Text(story.caption),
                      if (story.imageUrls.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _openRunFullScreenImage(
                            context,
                            title: story.authorName,
                            image: AuthenticatedCachedImage(
                              imageUrl: story.imageUrls.first,
                              fit: BoxFit.contain,
                              errorWidget: (_, __, ___) => const Text(
                                'Run image unavailable',
                                style: TextStyle(color: Colors.white),
                              ),
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: AuthenticatedCachedImage(
                              imageUrl: story.imageUrls.first,
                              fit: BoxFit.contain,
                              errorWidget: (_, __, ___) =>
                                  const Text('Run image unavailable'),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
