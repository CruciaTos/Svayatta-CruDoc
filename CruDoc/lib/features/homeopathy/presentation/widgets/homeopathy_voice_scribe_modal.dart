import 'package:flutter/material.dart';
import 'package:doctor_management_app/core/services/voice_transcription_service.dart';
import 'package:doctor_management_app/core/utils/lifecycle_timer.dart';
import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:doctor_management_app/features/homeopathy/services/homeopathy_voice_scribe_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Full case consultation voice scribe modal.
///
/// Asks for the patient's consent, records the consultation narrative,
/// transcribes it with Gemini and reads the homeopathic totality from it.
/// The doctor then reviews what it would fill in (only empty fields; what
/// it heard differently from their own text is shown, never applied) and
/// anything it was unsure of, before anything reaches the case sheet.
class HomeopathyVoiceScribeModal extends StatefulWidget {
  final HomeopathyCaseSheet existingSheet;

  /// The patient's name, kept out of what the AI is sent.
  final List<String> patientNames;

  const HomeopathyVoiceScribeModal({
    super.key,
    required this.existingSheet,
    this.patientNames = const [],
  });

  /// Displays the modal; returns the reviewed proposal, or null if the
  /// doctor closed it or discarded what was heard.
  static Future<CaseSheetScribeResult?> show(
    BuildContext context, {
    required HomeopathyCaseSheet existingSheet,
    List<String> patientNames = const [],
  }) {
    return showModalBottomSheet<CaseSheetScribeResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => HomeopathyVoiceScribeModal(
        existingSheet: existingSheet,
        patientNames: patientNames,
      ),
    );
  }

  @override
  State<HomeopathyVoiceScribeModal> createState() =>
      _HomeopathyVoiceScribeModalState();
}

class _HomeopathyVoiceScribeModalState extends State<HomeopathyVoiceScribeModal>
    with TickerProviderStateMixin {
  final _transcriptionService = VoiceTranscriptionService.instance;
  final _scribeService = HomeopathyVoiceScribeService.instance;

  late AnimationController _pulseController;
  late AnimationController _waveController;
  LifecyclePeriodicTimer? _amplitudeTimer;

  /// Nothing is recorded until the patient has agreed.
  bool _awaitingConsent = true;
  bool _isRecording = false;
  bool _isProcessing = false;

  /// What the AI would fill in, waiting for the doctor's review.
  CaseSheetScribeResult? _proposal;
  String _processingStage = '';
  String? _errorMessage;
  DateTime? _recordingStartedAt;
  int _secondsRecorded = 0;
  List<double> _amplitudeBars = List.filled(9, 0.2);

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );

    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _stopTimers();
    _pulseController.dispose();
    _waveController.dispose();
    super.dispose();
  }

  void _onRecordingTick() {
    final started = _recordingStartedAt;
    if (!mounted || !_isRecording || started == null) return;
    final secs = DateTime.now().difference(started).inSeconds;
    if (secs != _secondsRecorded) {
      setState(() {
        _secondsRecorded = secs;
      });
    }
    // Auto-stop at 5 minutes
    if (_secondsRecorded >= 300) {
      _stopAndProcess();
    }
  }

  void _stopTimers() {
    _recordingStartedAt = null;
    SecondClock.instance.removeListener(_onRecordingTick);
    _amplitudeTimer?.cancel();
    _amplitudeTimer = null;
  }

  String get _formattedTimer {
    final m = (_secondsRecorded ~/ 60).toString().padLeft(2, '0');
    final s = (_secondsRecorded % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _startRecording() async {
    _stopTimers();
    setState(() {
      _awaitingConsent = false;
      _proposal = null;
      _isRecording = true;
      _isProcessing = false;
      _errorMessage = null;
      _secondsRecorded = 0;
    });

    try {
      await _transcriptionService.startRecording();
      _pulseController.repeat(reverse: true);

      _recordingStartedAt = DateTime.now();
      SecondClock.instance.addListener(_onRecordingTick);

      _amplitudeTimer = LifecyclePeriodicTimer(
        const Duration(milliseconds: 100),
        (_) async {
        if (!mounted || !_isRecording) return;
        final amp = await _transcriptionService.getAmplitude();
        final normalized = ((amp.current + 60) / 60).clamp(0.12, 1.0);

        setState(() {
          _amplitudeBars = List.generate(9, (i) {
            final variance = (i - 4).abs() * 0.08;
            return (normalized - variance).clamp(0.15, 1.0);
          });
        });
      });
    } on VoiceTranscriptionException catch (e) {
      _stopTimers();
      _pulseController.stop();
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _errorMessage = e.message;
      });
    } catch (e) {
      _stopTimers();
      _pulseController.stop();
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _errorMessage = 'Could not access microphone: $e';
      });
    }
  }

  Future<void> _stopAndProcess() async {
    if (!_isRecording) return;
    _stopTimers();
    _pulseController.stop();

    setState(() {
      _isRecording = false;
      _isProcessing = true;
      _processingStage = 'Transcribing consultation recording...';
      _errorMessage = null;
    });

    try {
      final transcript = await _transcriptionService.stopAndTranscribe();
      if (!mounted) return;

      if (transcript.isEmpty) {
        setState(() {
          _isProcessing = false;
          _errorMessage =
              'No speech detected. Please speak louder and closer to the mic.';
        });
        return;
      }

      setState(() {
        _processingStage =
            'Extracting homeopathic totality, rubrics & symptoms...';
      });

      final proposal = await _scribeService.extractFromTranscript(
        transcript,
        existingSheet: widget.existingSheet,
        maskNames: widget.patientNames,
      );

      if (!mounted) return;

      // Shown for review; nothing reaches the case sheet yet.
      setState(() {
        _isProcessing = false;
        _proposal = proposal;
      });
    } on CaseScribeException catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = e.message;
      });
    } on VoiceTranscriptionException catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = 'Processing failed: $e';
      });
    }
  }

  Future<void> _cancelRecording() async {
    _stopTimers();
    _pulseController.stop();
    if (_isRecording) await _transcriptionService.cancelRecording();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(CruRadius.card),
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        CruSpace.s24,
        CruSpace.s16,
        CruSpace.s24,
        CruSpace.s24 + bottomInset,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: CruSpace.s32 + CruSpace.s16,
              height: CruSpace.s4,
              decoration: BoxDecoration(
                color: c.track,
                borderRadius: BorderRadius.circular(CruRadius.full),
              ),
            ),
          ),
          const SizedBox(height: CruSpace.s16),
          Row(
            children: [
              Container(
                width: CruSize.iconTile,
                height: CruSize.iconTile,
                decoration: BoxDecoration(
                  color: c.aiTint,
                  borderRadius: BorderRadius.circular(CruRadius.iconTile),
                ),
                child: Center(child: CruIcon(CruIcons.sparkle, color: c.ai)),
              ),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'AI case scribe',
                      style: CruType.headline.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s2),
                    Text(
                      'Speak the whole consultation or case story in one go.',
                      style: CruType.caption.tint(c.label2),
                    ),
                  ],
                ),
              ),
              CruIconButton(
                icon: CruIcons.close,
                onPressed: _cancelRecording,
                semanticLabel: 'Close',
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s24),
          if (_awaitingConsent)
            _buildConsentUI(c)
          else if (_isRecording)
            _buildRecordingUI(c)
          else if (_isProcessing)
            _buildProcessingUI(c)
          else if (_errorMessage != null)
            _buildErrorUI(c)
          else if (_proposal != null)
            _buildReviewUI(c, _proposal!),
        ],
      ),
    );
  }

  /// Ask first: one tap records the patient's agreement and starts.
  Widget _buildConsentUI(CruColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('BEFORE YOU BEGIN', style: CruType.groupLabel.tint(c.label3)),
        const SizedBox(height: CruSpace.s8),
        Text(
          'Ask the patient if this consultation can be recorded. The '
          'recording is sent to Google’s Gemini AI to be transcribed, then '
          'deleted. The AI only fills empty fields on the case sheet, and you '
          'check what it heard before anything is added.',
          style: CruType.text.tint(c.label2),
        ),
        const SizedBox(height: CruSpace.s20),
        CruButton(
          label: 'Patient agreed, start recording',
          icon: CruIcons.mic,
          large: true,
          expand: true,
          onPressed: _startRecording,
        ),
        const SizedBox(height: CruSpace.s12),
        Center(
          child: CruLink(
            label: 'Patient declined, don’t record',
            color: c.label2,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }

  /// What the AI would fill in, what it heard differently from the doctor's
  /// own text (kept), and what it couldn't make out. Applied only on tap.
  Widget _buildReviewUI(CruColors c, CaseSheetScribeResult proposal) {
    final unclear = proposal.unclear;
    final filled = proposal.filled;
    final differs = proposal.differs;

    Widget change(CaseSheetFieldChange f, {required bool kept}) => Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(f.label, style: CruType.caption.w600.tint(c.label2)),
          const SizedBox(height: CruSpace.s2),
          if (kept) ...[
            Text('Yours: ${f.current}', style: CruType.text.tint(c.label)),
            Text('Heard: ${f.heard}', style: CruType.text.tint(c.ai)),
          ] else
            Text(
              f.current.isEmpty ? f.heard : '${f.current} + ${f.heard}',
              style: CruType.text.tint(c.ai),
            ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.5,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'AI draft. Review and correct before you use it.',
                  style: CruType.caption.tint(c.label3),
                ),
                const SizedBox(height: CruSpace.s12),
                if (unclear.isNotEmpty) ...[
                  Text(
                    '⚠ Check: $unclear',
                    style: CruType.subhead.tint(c.amberText),
                  ),
                  const SizedBox(height: CruSpace.s16),
                ],
                if (filled.isEmpty && differs.isEmpty)
                  Text(
                    'Nothing new for the case sheet was heard in the '
                    'recording.',
                    style: CruType.text.tint(c.label2),
                  ),
                if (filled.isNotEmpty) ...[
                  Text(
                    filled.length == 1
                        ? 'WILL FILL 1 EMPTY FIELD'
                        : 'WILL FILL ${filled.length} EMPTY FIELDS',
                    style: CruType.groupLabel.tint(c.label3),
                  ),
                  const SizedBox(height: CruSpace.s8),
                  for (final f in filled) change(f, kept: false),
                ],
                if (differs.isNotEmpty) ...[
                  const SizedBox(height: CruSpace.s8),
                  Text(
                    'HEARD DIFFERENTLY · YOUR TEXT KEPT',
                    style: CruType.groupLabel.tint(c.label3),
                  ),
                  const SizedBox(height: CruSpace.s8),
                  for (final f in differs) change(f, kept: true),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: CruSpace.s16),
        Row(
          children: [
            Expanded(
              child: CruButton(
                label: 'Discard',
                kind: CruButtonKind.secondary,
                large: true,
                expand: true,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: CruButton(
                label: 'Fill case sheet',
                icon: CruIcons.check,
                large: true,
                expand: true,
                onPressed: proposal.hasChanges
                    ? () => Navigator.of(context).pop(proposal)
                    : null,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildRecordingUI(CruColors c) {
    return Column(
      children: [
        // Live level bars in Ink Blue, the "now" colour.
        SizedBox(
          height: 72,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(9, (i) {
              final barHeight = CruSpace.s16 + (_amplitudeBars[i] * 50.0);
              return AnimatedContainer(
                duration: const Duration(milliseconds: 90),
                margin: const EdgeInsets.symmetric(horizontal: CruSpace.s4),
                width: CruSpace.s6,
                height: barHeight,
                decoration: BoxDecoration(
                  color: c.accent,
                  borderRadius: BorderRadius.circular(CruRadius.full),
                ),
              );
            }),
          ),
        ),
        const SizedBox(height: CruSpace.s16),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s16,
            vertical: CruSpace.s8,
          ),
          decoration: BoxDecoration(
            color: c.accentWash,
            borderRadius: BorderRadius.circular(CruRadius.full),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: CruSize.statusDot,
                height: CruSize.statusDot,
                decoration: BoxDecoration(
                  color: c.accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              Text(
                'Recording · $_formattedTimer',
                style: CruType.callout.w600.tabular.tint(c.accentText),
              ),
            ],
          ),
        ),
        const SizedBox(height: CruSpace.s16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(CruSpace.s12),
          decoration: BoxDecoration(
            color: c.inset,
            borderRadius: BorderRadius.circular(CruRadius.control),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Mention any of these naturally:',
                style: CruType.caption.w600.tint(c.label),
              ),
              const SizedBox(height: CruSpace.s4),
              Text(
                [
                  '• Chief complaints, sensations, locations and durations',
                  '• Modalities (worse at 3 PM, heat, cold drinks)',
                  '• Thermals (chilly or hot), thirst and food cravings',
                  '• Mind, fears, anxiety, family or work stress',
                  '• Remedy considered, potency and dose',
                ].join('\n'),
                style: CruType.caption.tint(c.label2),
              ),
            ],
          ),
        ),
        const SizedBox(height: CruSpace.s24),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CruButton(
              label: 'Cancel',
              kind: CruButtonKind.secondary,
              onPressed: _cancelRecording,
            ),
            const SizedBox(width: CruSpace.s12),
            CruButton(
              label: 'Finish and fill',
              icon: CruIcons.sparkle,
              onPressed: _stopAndProcess,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildProcessingUI(CruColors c) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s32),
      child: Column(
        children: [
          SizedBox.square(
            dimension: CruSpace.s32 + CruSpace.s16,
            child: CircularProgressIndicator(strokeWidth: 3, color: c.ai),
          ),
          const SizedBox(height: CruSpace.s24),
          Text(
            'Reading the consultation',
            style: CruType.headline.tint(c.label),
          ),
          const SizedBox(height: CruSpace.s8),
          Text(
            _processingStage,
            style: CruType.caption.w500.tint(c.ai),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: CruSpace.s6),
          Text(
            'Totality, modalities, generals and mental rubrics.',
            style: CruType.caption.tint(c.label2),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildErrorUI(CruColors c) {
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(CruSpace.s14),
          decoration: BoxDecoration(
            color: c.inset,
            borderRadius: BorderRadius.circular(CruRadius.control),
          ),
          child: Row(
            children: [
              CruIcon(CruIcons.warning, color: c.label2),
              const SizedBox(width: CruSpace.s10),
              Expanded(
                child: Text(
                  _errorMessage ?? 'Something went wrong while processing.',
                  style: CruType.text.tint(c.label),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: CruSpace.s20),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CruButton(
              label: 'Cancel',
              kind: CruButtonKind.secondary,
              onPressed: () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: CruSpace.s12),
            CruButton(
              label: 'Try again',
              icon: CruIcons.mic,
              onPressed: _startRecording,
            ),
          ],
        ),
      ],
    );
  }
}
