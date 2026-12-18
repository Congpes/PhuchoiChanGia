import '../models/recording_history.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/gait_data.dart';
import '../config/measurement_config.dart';
import '../services/gait_analysis_service.dart';

class SessionProvider extends ChangeNotifier {
  SessionProvider({GaitAnalysisService? gaitAnalysisService})
      : _gaitAnalysisService =
            gaitAnalysisService ?? const GaitAnalysisService() {
    fetchPatients();
  }

  final GaitAnalysisService _gaitAnalysisService;
  List<Patient> _patients = [];
  Patient? _activePatient;
  GaitSession? _activeSession;
  int _activeTabIndex = 0;
  int _referenceReplayRequest = 0;
  bool _isLoading = false;
  bool _patientListUnavailable = false;
  Timer? _recordTimer;
  bool _syncingRecordingStatus = false;
  int _recordingGeneration = 0;
  String? _recordingArchiveId, _recordingArchiveSessionId;
  String? get recordingArchiveId => _recordingArchiveSessionId == _activeSession?.id
      ? _recordingArchiveId : null;
  void _bindArchive(String sessionId, dynamic response) {
    _recordingArchiveSessionId = sessionId;
    _recordingArchiveId = response is Map ? response['archiveId']?.toString() : null;
  }
  final _sinceRecordingStatus = Stopwatch();
  Map? _cameraFsrSync;
  Map? get cameraFsrSync => _cameraFsrSync;

  // The status poll runs twice a second. Timestamp a click between polls
  // from the last backend measurement, never by counting timer callbacks.
  double? recordingPosition(GaitSession session) {
    if (!session.isRecording || session.id != _activeSession?.id ||
        !_sinceRecordingStatus.isRunning || _sinceRecordingStatus.elapsedMilliseconds > 2000) {
      return null;
    }
    return session.recordingElapsedSec + _sinceRecordingStatus.elapsedMicroseconds / 1000000;
  }
  List<String> _lastRecordingWarnings = const [];

  List<Patient> get patients => _patients;
  Patient? get activePatient => _activePatient;
  GaitSession? get activeSession => _activeSession;
  int get activeTabIndex => _activeTabIndex;
  int get referenceReplayRequest => _referenceReplayRequest;
  bool get isLoading => _isLoading;
  bool get patientListUnavailable => _patientListUnavailable;
  List<String> get lastRecordingWarnings => _lastRecordingWarnings;

  // Backward compatible getter for existing widgets
  GaitSession get session => _activeSession ?? GaitSession();

  RecordingSource? analysisRequest;
  int analysisRequestSerial=0;
  JsonMap? historyAnchor;
  bool openRecording(RecordingSource source){
    final owner=_activePatient?.sessions.where((s)=>s.id==source.sessionId).firstOrNull;
    if (owner==null||_activePatient?.id!=source.patientId||_activeSession?.isRecording==true||
      !source.linked||source.end<=source.start||source.data['status']!='complete') {
      return false;
    }
    _activeSession=owner;
    analysisRequest=source;
    analysisRequestSerial++;
    setTabIndex(3);
    return true;
  }
  void anchorHistory(String scanId,int revision){
    if(_activePatient==null||_activeSession==null)return;
    historyAnchor={'patientId':_activePatient!.id,'sessionId':_activeSession!.id,'scanId':scanId,'analysisRevision':revision};
    setTabIndex(4);
  }

  void setTabIndex(int index) {
    _activeTabIndex = index;
    notifyListeners();
  }

  void openReferenceReplayInScan() {
    _referenceReplayRequest += 1;
    _activeTabIndex = 2;
    notifyListeners();
  }

  void setPhase(SessionPhase phase) {
    if (_activeSession != null) {
      _activeSession!.phase = phase;
      notifyListeners();
    }
  }

  void setPlaybackSec(double sec) {
    if (_activeSession != null) {
      _activeSession!.playbackSec = sec < 0 ? 0 : sec;
      notifyListeners();
    }
  }

  Future<void> fetchPatients() async {
    _isLoading = true;
    _patientListUnavailable = false;
    notifyListeners();
    try {
      final response =
          await http.get(Uri.parse('http://localhost:8000/patients')).timeout(
                const Duration(seconds: 4),
              );
      if (response.statusCode == 200) {
        final list = jsonDecode(response.body) as List;
        _patients = list.map((x) => _parsePatient(x)).toList();
        if (_patients.isNotEmpty) {
          if (_activePatient != null) {
            final index =
                _patients.indexWhere((p) => p.id == _activePatient!.id);
            if (index != -1) {
              _activePatient = _patients[index];
              if (_activePatient!.sessions.isNotEmpty) {
                if (_activeSession != null) {
                  final sIndex = _activePatient!.sessions
                      .indexWhere((s) => s.id == _activeSession!.id);
                  if(sIndex!=-1){
                    _activePatient!.sessions[sIndex].exercise=_activeSession!.exercise;
                    _activePatient!.sessions[sIndex].assistiveDevice=_activeSession!.assistiveDevice;
                  }
                  _activeSession = sIndex != -1
                      ? _activePatient!.sessions[sIndex]
                      : _activePatient!.sessions.last;
                } else {
                  _activeSession = _activePatient!.sessions.last;
                }
              } else {
                _activeSession = null;
              }
            } else {
              _activePatient = null;
              _activeSession = null;
            }
          } else {
            _activePatient = null;
            _activeSession = null;
          }
        }
      } else {
        _patientListUnavailable = true;
      }
    } catch (e) {
      _patientListUnavailable = true;
      debugPrint('Error fetching patients: $e');
    }
    _isLoading = false;
    notifyListeners();
  }

  Patient _parsePatient(Map<String, dynamic> json) {
    final sessionsList = json['sessions'] as List? ?? [];
    final notesList = json['clinicalNotes'] as List? ?? [];
    return Patient(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      age: json['age'] ?? 30,
      heightCm: (json['heightCm'] as num?)?.toDouble() ?? 170.0,
      weightKg: (json['weightKg'] as num?)?.toDouble() ?? 60.0,
      leftLegLengthCm: (json['leftLegLengthCm'] as num?)?.toDouble(),
      rightLegLengthCm: (json['rightLegLengthCm'] as num?)?.toDouble(),
      healthyLeg: json['healthyLeg'] == 'LEFT' ? LegSide.left : LegSide.right,
      prostheticLeg:
          json['prostheticLeg'] == 'LEFT' ? LegSide.left : LegSide.right,
      injuryHistory: json['injuryHistory'] ?? '',
      treatmentGoals: json['treatmentGoals'] ?? '',
      clinicalNotes: notesList.map((x) => _parseNote(x)).toList(),
      sessions: sessionsList.map((x) => _parseSession(x)).toList(),
    );
  }

  ClinicalNote _parseNote(Map<String, dynamic> json) {
    return ClinicalNote(
      id: json['id'] ?? '',
      patientId: json['patientId'] ?? '',
      sessionId: json['sessionId'] ?? '',
      pinnedScanId: json['pinnedScanId'],
      noteType: json['noteType'] ?? 'history',
      content: json['content'] ?? '',
      createdAt:
          DateTime.parse(json['createdAt'] ?? DateTime.now().toIso8601String()),
    );
  }

  GaitSession _parseSession(Map<String, dynamic> json) {
    final scansList = json['scans'] as List? ?? [];
    return GaitSession(
      id: json['id'] ?? '',
      createdAt:
          DateTime.parse(json['createdAt'] ?? DateTime.now().toIso8601String()),
      phase: SessionPhase.analyze,
      isPracticeMode:
          json['isPracticeMode'] == 1 || json['isPracticeMode'] == true,
      isReference: json['isReference'] == true || json['isReference'] == 1,
      baseline: json['baseline'] != null
          ? _parseScan(json['baseline'], json['baseline']['scanId']?.toString() ?? 'baseline')
          : null,
      scans: scansList.map((x) => _parseScan(x, x['scanId'] ?? '')).toList(),
    );
  }

  ScanResult _parseScan(Map<String, dynamic> json, String id) {
    return ScanResult(
      id: id,
      label: json['label'] ?? '',
      durationSec: (json['durationSec'] as num?)?.toDouble() ??
          MeasurementConfig.recordingDurationSec,
      leftKnee: GaitCycleCurve(
        label: 'Gối trái',
        angles: List<double>.from((json['leftKnee'] as List? ?? [])
            .map((x) => (x as num).toDouble())),
      ),
      rightKnee: GaitCycleCurve(
        label: 'Gối phải',
        angles: List<double>.from((json['rightKnee'] as List? ?? [])
            .map((x) => (x as num).toDouble())),
      ),
      leftAnkle: GaitCycleCurve(
        label: 'Cổ chân trái',
        angles: List<double>.from((json['leftAnkle'] as List? ?? [])
            .map((x) => (x as num).toDouble())),
      ),
      rightAnkle: GaitCycleCurve(
        label: 'Cổ chân phải',
        angles: List<double>.from((json['rightAnkle'] as List? ?? [])
            .map((x) => (x as num).toDouble())),
      ),
      leftHip: GaitCycleCurve(
        label: 'Hông trái',
        angles: List<double>.from(
            (json['leftHip'] as List? ?? []).map((x) => (x as num).toDouble())),
      ),
      rightHip: GaitCycleCurve(
        label: 'Hông phải',
        angles: List<double>.from((json['rightHip'] as List? ?? [])
            .map((x) => (x as num).toDouble())),
      ),
      pelvicTilt:
          json['pelvicTilt'] != null && (json['pelvicTilt'] as List).isNotEmpty
              ? GaitCycleCurve(
                  label: 'Nghiêng hông',
                  angles: List<double>.from((json['pelvicTilt'] as List)
                      .map((x) => (x as num).toDouble())),
                )
              : null,
      cadence: (json['cadence'] as num?)?.toDouble(),
      strideLength: (json['strideLength'] as num?)?.toDouble(),
      actualAdjustmentDegrees:
          (json['actualAdjustmentDegrees'] as num?)?.toDouble() ?? 0.0,
      actualAdjustmentNotes: json['actualAdjustmentNotes'] ?? '',
      recordedAt: json['recordedAt'] != null
          ? DateTime.parse(json['recordedAt'])
          : null,
      plantarLoadSymmetry: (json['plantarLoadSymmetry'] as num?)?.toDouble(),
      copTrajectory: json['copTrajectory'] as List? ?? const [],
      fatigueFlag: json['fatigueFlag'] ?? 0,
      fatigueSlope: (json['fatigueSlope'] as num?)?.toDouble() ?? 0.0,
      segmentId: json['segmentId'],
    );
  }

  Future<void> createPatient(String name, int age, double height, double weight,
      LegSide healthy, LegSide prosthetic,
      {double? leftLegLengthCm,
      double? rightLegLengthCm,
      String injuryHistory = '',
      String treatmentGoals = ''}) async {
    _isLoading = true;
    notifyListeners();
    try {
      final body = {
        "name": name,
        "age": age,
        "heightCm": height,
        "weightKg": weight,
        "leftLegLengthCm": leftLegLengthCm,
        "rightLegLengthCm": rightLegLengthCm,
        "healthyLeg": healthy == LegSide.left ? "LEFT" : "RIGHT",
        "prostheticLeg": prosthetic == LegSide.left ? "LEFT" : "RIGHT",
        "injuryHistory": injuryHistory,
        "treatmentGoals": treatmentGoals
      };
      final response = await http
          .post(
            Uri.parse('http://localhost:8000/patients'),
            headers: {"Content-Type": "application/json"},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final newP = _parsePatient(jsonDecode(response.body));
        _patients.add(newP);
        _activePatient = newP;
        _activeSession = null;
      } else {
        throw Exception("Server phản hồi mã lỗi: ${response.statusCode}");
      }
    } catch (e) {
      debugPrint('Error creating patient: $e');
      _isLoading = false;
      notifyListeners();
      rethrow;
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<bool> updatePatientDetails(
      String patientId,
      String name,
      int age,
      double height,
      double weight,
      double? leftLegLengthCm,
      double? rightLegLengthCm,
      LegSide healthy,
      LegSide prosthetic,
      String injuryHistory,
      String treatmentGoals) async {
    _isLoading = true;
    notifyListeners();
    try {
      final body = {
        "name": name,
        "age": age,
        "heightCm": height,
        "weightKg": weight,
        "leftLegLengthCm": leftLegLengthCm,
        "rightLegLengthCm": rightLegLengthCm,
        "healthyLeg": healthy == LegSide.left ? "LEFT" : "RIGHT",
        "prostheticLeg": prosthetic == LegSide.left ? "LEFT" : "RIGHT",
        "injuryHistory": injuryHistory,
        "treatmentGoals": treatmentGoals
      };
      final response = await http
          .put(
            Uri.parse('http://localhost:8000/patients/$patientId'),
            headers: {"Content-Type": "application/json"},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        await fetchPatients();
        return true;
      } else {
        throw Exception("Server phản hồi mã lỗi: ${response.statusCode}");
      }
    } catch (e) {
      debugPrint('Error updating patient: $e');
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> startNewSession({
    bool isPracticeMode = false,
    bool isReference = false,
  }) async {
    if (_activePatient == null) return;
    _isLoading = true;
    notifyListeners();
    try {
      final body = {
        "isPracticeMode": isPracticeMode,
        "isReference": isReference,
      };
      final response = await http
          .post(
              Uri.parse(
                  'http://localhost:8000/patients/${_activePatient!.id}/sessions'),
              headers: {"Content-Type": "application/json"},
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final newS = _parseSession(jsonDecode(response.body));
        _activePatient!.sessions.add(newS);
        _activeSession = newS;
        _activeSession!.phase = SessionPhase.baseline; // default tab 2 mode
        _activeTabIndex = 1; // switch to Tab 2
      } else {
        throw Exception("Server phản hồi mã lỗi: ${response.statusCode}");
      }
    } catch (e) {
      debugPrint('Error starting session: $e');
      _isLoading = false;
      notifyListeners();
      rethrow;
    }
    _isLoading = false;
    notifyListeners();
  }

  void selectPatient(Patient patient) {
    if(_activePatient?.id!=patient.id){
      historyAnchor=null;
      analysisRequest=null;
    }
    _activePatient = patient;
    if (_activePatient!.sessions.isNotEmpty) {
      _activeSession = _activePatient!.sessions.last;
    } else {
      _activeSession = null;
    }
    notifyListeners();
  }

  void selectSession(GaitSession session) {
    analysisRequest=null;
    _activeSession = session;
    notifyListeners();
  }

  void startRecording() {
    final s = _activeSession;
    if (s == null || s.isRecording || _activePatient == null) return;

    s.isRecording = true;
    s.recordingElapsedSec = 0;

    final healthyStr = _activePatient!.healthyLeg.name.toUpperCase();
    final prostheticStr = _activePatient!.prostheticLeg.name.toUpperCase();

    String scanType = "baseline";
    if (s.phase != SessionPhase.baseline) {
      scanType = "scan_${s.scans.length + 1}";
    }

    http
        .post(Uri.parse(
            'http://localhost:8000/start_recording?session_id=${s.id}&scan_type=$scanType&duration=${MeasurementConfig.recordingDurationSec}&healthy=$healthyStr&prosthetic=$prostheticStr'))
        .catchError((e) {
      debugPrint('Error starting backend recording: $e');
      return http.Response('Error', 500);
    });

    _recordTimer?.cancel();
    _recordTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      s.recordingElapsedSec += 0.1;
      s.playbackSec = s.recordingElapsedSec;
      notifyListeners();
    });
    notifyListeners();
  }

  Future<void> stopRecording() async {
    final s = _activeSession;
    if (s == null || !s.isRecording) return;

    _recordTimer?.cancel();
    _recordTimer = null;
    s.isRecording = false;
    notifyListeners();

    _isLoading = true;
    notifyListeners();

    try {
      // Call backend stop recording to trigger save of default segment
      await http.post(Uri.parse('http://localhost:8000/stop_recording'));
      await Future.delayed(const Duration(milliseconds: 1200));
      await fetchPatients();
      if (_activePatient != null) {
        _activePatient = _patients.firstWhere((p) => p.id == _activePatient!.id,
            orElse: () => _activePatient!);
        if (_activeSession != null) {
          _activeSession = _activePatient!.sessions.firstWhere(
              (se) => se.id == _activeSession!.id,
              orElse: () => _activeSession!);
        }
      }
    } catch (e) {
      debugPrint('Error re-fetching patients: $e');
    }

    _isLoading = false;

    if (s.phase == SessionPhase.baseline) {
      s.phase = SessionPhase.scan1;
      _activeTabIndex =
          3; // Analysis tab showing baseline (Tab 4 in 8-tab system)
    } else {
      s.phase = SessionPhase.analyze;
      _activeTabIndex = 3; // Analysis tab showing results
      if (_activeSession != null &&
          _activeSession!.baseline != null &&
          _activeSession!.scans.isNotEmpty) {
        _activeSession!.recommendations = _gaitAnalysisService.analyze(
          baseline: _activeSession!.baseline,
          scan: _activeSession!.scans.last,
          healthyLeg: _activePatient!.healthyLeg,
          prostheticLeg: _activePatient!.prostheticLeg,
        );
      }
    }

    notifyListeners();
  }

  Future<void> addMarker(String sessionId,
      {double? offset, String note = "Đánh dấu của Bác sĩ"}) async {
    try {
      final body = {"offset": offset, "note": note};
      await http.post(
        Uri.parse('http://localhost:8000/sessions/$sessionId/markers'),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode(body),
      );
    } catch (e) {
      debugPrint('Error creating marker: $e');
    }
  }

  Future<void> createSegmentAndScan(String sessionId, double startSec,
      double endSec, String scanType, String note) async {
    _isLoading = true;
    notifyListeners();
    try {
      final body = {
        "startOffsetSec": startSec,
        "endOffsetSec": endSec,
        "scanType": scanType,
        "note": note
      };
      final response = await http.post(
        Uri.parse('http://localhost:8000/sessions/$sessionId/segments'),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode(body),
      );
      if (response.statusCode == 200) {
        await fetchPatients();
        if (_activePatient != null) {
          _activePatient = _patients.firstWhere(
              (p) => p.id == _activePatient!.id,
              orElse: () => _activePatient!);
          _activeSession = _activePatient!.sessions.firstWhere(
              (se) => se.id == _activeSession!.id,
              orElse: () => _activeSession!);
        }
      }
    } catch (e) {
      debugPrint('Error creating segment: $e');
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> createClinicalNote(String noteType, String content,
      {String? pinnedScanId}) async {
    final p = _activePatient;
    final s = _activeSession;
    if (p == null || s == null) return;

    _isLoading = true;
    notifyListeners();
    try {
      final body = {
        "sessionId": s.id,
        "noteType": noteType,
        "content": content,
        "pinnedScanId": pinnedScanId
      };
      final response = await http.post(
        Uri.parse('http://localhost:8000/patients/${p.id}/notes'),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode(body),
      );
      if (response.statusCode == 200) {
        await fetchPatients();
        if (_activePatient != null) {
          _activePatient = _patients.firstWhere(
              (p) => p.id == _activePatient!.id,
              orElse: () => _activePatient!);
        }
      }
    } catch (e) {
      debugPrint('Error creating note: $e');
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> saveActualAdjustment(double degrees, String notes) async {
    final s = _activeSession;
    if (s == null || s.scans.isEmpty) return;

    _isLoading = true;
    notifyListeners();

    final activeScan = s.scans.last;
    try {
      final body = {"degrees": degrees, "notes": notes};
      final response = await http.post(
        Uri.parse(
            'http://localhost:8000/scans/${s.id}/${activeScan.id}/adjustment'),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode(body),
      );
      if (response.statusCode == 200) {
        await fetchPatients();
        if (_activePatient != null) {
          _activePatient = _patients.firstWhere(
              (p) => p.id == _activePatient!.id,
              orElse: () => _activePatient!);
          if (_activeSession != null) {
            _activeSession = _activePatient!.sessions.firstWhere(
                (se) => se.id == _activeSession!.id,
                orElse: () => _activeSession!);
          }
        }
      }
    } catch (e) {
      debugPrint('Error saving adjustment: $e');
    }
    _isLoading = false;
    notifyListeners();
  }

  void startRescan() {
    final s = _activeSession;
    if (s == null) return;
    s.phase = SessionPhase.scan2;
    s.recordingElapsedSec = 0;
    _activeTabIndex = 2; // Tab 3: Scan (Giao diện 8-tab)
    notifyListeners();
  }

  void resetSession() {
    _recordTimer?.cancel();
    if (_activePatient != null) {
      startNewSession();
    }
    notifyListeners();
  }

  String? get comparisonSummary {
    final s = _activeSession;
    if (s == null || s.scans.length < 2) return null;
    return _gaitAnalysisService.compareScans(
      s.scans.first,
      s.scans.last,
      _activePatient!.prostheticLeg,
    );
  }

  Future<String?> startContinuousRecording() async {
    final s = _activeSession;
    final patient = _activePatient;
    if (s == null || patient == null || s.isRecording) return null;
    try {
      final response = await http.post(Uri.parse(
        'http://127.0.0.1:8000/recording/start?session_id=${s.id}'
        '&healthy=${patient.healthyLeg.name.toUpperCase()}'
        '&prosthetic=${patient.prostheticLeg.name.toUpperCase()}'
        '&exercise=${Uri.encodeQueryComponent(s.exercise)}'
        '&assistive_device=${Uri.encodeQueryComponent(s.assistiveDevice)}'
        '&require_fsr=false',
      ));
      if (response.statusCode != 200) {
        _lastRecordingWarnings = const [];
        return 'Kh\u00f4ng th\u1ec3 b\u1eaft \u0111\u1ea7u ghi: ${response.body}';
      }
      final decoded = jsonDecode(response.body);
      _bindArchive(s.id, decoded);
      _lastRecordingWarnings = decoded is Map && decoded['warnings'] is List
          ? (decoded['warnings'] as List)
              .map((item) => item.toString())
              .toList(growable: false)
          : const [];
      _recordingGeneration++;
      _cameraFsrSync = null;
      _sinceRecordingStatus.stop();
      s.isRecording = true;
      s.recordingElapsedSec = 0;
      s.playbackSec = 0;
      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
        syncRecordingStatus();
      });
      await syncRecordingStatus();
      notifyListeners();
      return null;
    } catch (error) {
      _lastRecordingWarnings = const [];
      return 'Kh\u00f4ng nh\u1eadn \u0111\u01b0\u1ee3c ph\u1ea3n h\u1ed3i backend. H\u00e3y kh\u1edfi \u0111\u1ed9ng l\u1ea1i backend.';
    }
  }

  Future<void> syncRecordingStatus() async {
    final s = _activeSession;
    if (s == null || _syncingRecordingStatus) return;
    _syncingRecordingStatus = true;
    final generation = _recordingGeneration;
    try {
      final response = await http
          .get(Uri.parse('http://127.0.0.1:8000/camera-status'))
          .timeout(const Duration(seconds: 2));
      if (generation != _recordingGeneration || s != _activeSession) return;
      if (response.statusCode != 200) throw Exception('Mất kết nối máy đo');
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final recording = body['recording'] as Map<String, dynamic>?;
      if (recording == null) return;
      final backendActive = recording['active'] == true;
      final backendSession = recording['sessionId']?.toString() ?? '';
      if (backendActive && backendSession == s.id) {
        if (recording['archiveId'] != null) _bindArchive(s.id, recording);
        final elapsed = (recording['elapsed'] as num?)?.toDouble() ?? 0.0;
        s.isRecording = true;
        _cameraFsrSync = body['cameraFsrSync'] as Map?;
        _sinceRecordingStatus..reset()..start();
        s.recordingElapsedSec = elapsed;
        s.playbackSec = elapsed;
        _recordTimer?.cancel();
        _recordTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
          syncRecordingStatus();
        });
        notifyListeners();
      } else if (!backendActive && s.isRecording) {
        _recordTimer?.cancel();
        _recordTimer = null;
        s.isRecording = false;
        notifyListeners();
      }
    } catch (_) {
      if (generation == _recordingGeneration && _cameraFsrSync != null) {
        _cameraFsrSync = null;
        notifyListeners();
      }
    } finally {
      _syncingRecordingStatus = false;
    }
  }

  Future<String?> stopContinuousRecording() async {
    final s = _activeSession;
    if (s == null || !s.isRecording) return null;
    final sessionId = s.id;
    var elapsed = recordingPosition(s) ?? s.recordingElapsedSec;
    _recordingGeneration++;
    _sinceRecordingStatus.stop();
    _cameraFsrSync = null;
    _recordTimer?.cancel();
    _recordTimer = null;
    s.isRecording = false;
    notifyListeners();
    try {
      final response = await http.post(
        Uri.parse('http://127.0.0.1:8000/recording/stop'),
      );
      if (response.statusCode != 200) {
        return 'Kh\u00f4ng th\u1ec3 d\u1eebng ghi: ${response.body}';
      }
      final decoded = jsonDecode(response.body);
      _bindArchive(s.id, decoded);
      _lastRecordingWarnings = decoded is Map && decoded['warnings'] is List
          ? (decoded['warnings'] as List)
              .map((item) => item.toString())
              .toList(growable: false)
          : const [];
      await fetchPatients();
      final refreshedPatient =
          _patients.where((p) => p.id == _activePatient?.id).firstOrNull;
      if (refreshedPatient != null) {
        _activePatient = refreshedPatient;
        final refreshedSession = refreshedPatient.sessions
            .where((item) => item.id == sessionId)
            .firstOrNull;
        if (refreshedSession != null) {
          _activeSession = refreshedSession;
          if (decoded is Map && decoded['durationSec'] is num) {
            elapsed = (decoded['durationSec'] as num).toDouble();
          }
          refreshedSession.recordingElapsedSec = elapsed;
          refreshedSession.playbackSec = elapsed;
        }
      }
      notifyListeners();
      return null;
    } catch (error) {
      return 'Kh\u00f4ng nh\u1eadn \u0111\u01b0\u1ee3c ph\u1ea3n h\u1ed3i backend. H\u00e3y kh\u1edfi \u0111\u1ed9ng l\u1ea1i backend.';
    }
  }

  Future<String?> createVirtualSegment(
    double startSec,
    double endSec,
    String note,
  ) async {
    final s = _activeSession;
    if (s == null) return 'Ch\u01b0a c\u00f3 phi\u00ean \u0111o.';
    try {
      final response = await http.post(
        Uri.parse('http://127.0.0.1:8000/segments-v2/${s.id}'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          if (recordingArchiveId != null) 'archiveId': recordingArchiveId,
          'startOffsetSec': startSec,
          'endOffsetSec': endSec,
          'scanType': s.isReference ? 'reference_segment' : 'segment',
          'note': note,
        }),
      );
      if (response.statusCode != 200) {
        try {
          final body = jsonDecode(response.body);
          return body['detail']?.toString() ??
              'Kh\u00f4ng l\u01b0u \u0111\u01b0\u1ee3c \u0111o\u1ea1n ph\u00e2n t\u00edch.';
        } catch (_) {
          return 'Kh\u00f4ng l\u01b0u \u0111\u01b0\u1ee3c \u0111o\u1ea1n ph\u00e2n t\u00edch.';
        }
      }
      // The clip and its scan are persisted by the backend. Refresh the
      // active session so Analysis can resolve the new clip's scan data
      // immediately, while keeping the live recording UI state intact.
      final phase = s.phase;
      final isRecording = s.isRecording;
      final elapsed = s.recordingElapsedSec;
      final playback = s.playbackSec;
      await fetchPatients();
      final refreshed = _activeSession;
      if (refreshed != null && refreshed.id == s.id) {
        refreshed.phase = phase;
        refreshed.isRecording = isRecording;
        refreshed.recordingElapsedSec = elapsed;
        refreshed.playbackSec = playback;
        notifyListeners();
      }
      return null;
    } catch (error) {
      return 'Kh\u00f4ng nh\u1eadn \u0111\u01b0\u1ee3c ph\u1ea3n h\u1ed3i backend. H\u00e3y kh\u1edfi \u0111\u1ed9ng l\u1ea1i backend.';
    }
  }

  @override
  void dispose() {
    _recordingGeneration++;
    _recordTimer?.cancel();
    super.dispose();
  }
}
