import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:health_tribe_app/shared/widgets/metric_summary_cell.dart';
import 'package:health_tribe_app/core/services/share_link_service.dart';

class ChallengeFinishedPage extends StatefulWidget {
  final String challengeId;
  final BuddyChallenge? initialChallenge;

  const ChallengeFinishedPage({
    super.key,
    required this.challengeId,
    this.initialChallenge,
  });

  @override
  State<ChallengeFinishedPage> createState() => _ChallengeFinishedPageState();
}

class _ChallengeFinishedPageState extends State<ChallengeFinishedPage> {
  BuddyChallenge? _challenge;
  ChallengeResult? _result;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _challenge ??= widget.initialChallenge;
      _result ??= widget.initialChallenge?.result;
    });

    try {
      final challenge = await BuddyService.getChallengeDetail(widget.challengeId);
      final result = await BuddyService.getChallengeResult(widget.challengeId);
      if (!mounted) return;
      setState(() {
        _challenge = challenge ?? _challenge ?? widget.initialChallenge;
        _result = result ?? challenge?.result ?? _result ?? widget.initialChallenge?.result;
        if (_challenge == null && _result == null) {
          _error = 'Challenge result not found.';
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _challenge ??= widget.initialChallenge;
        _result ??= widget.initialChallenge?.result;
        if (_challenge == null && _result == null) {
          _error = error.toString();
        }
      });
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;

    return Scaffold(
      backgroundColor: const Color(0xFF1FC16B),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator(color: Colors.white))
            : _error != null
                ? ApiErrorState(onRetry: _loadData)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(24, 10, 24, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        IconButton(
                          onPressed: () => Navigator.maybePop(context),
                          icon: const Icon(
                            Icons.arrow_back_ios,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                        const Spacer(),
                        Center(
                          child: Container(
                            width: 178,
                            height: 178,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.directions_run_rounded,
                              color: Color(0xFF1FC16B),
                              size: 72,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        const Center(
                          child: Text(
                            'Finished',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 18,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: MetricSummaryRow(
                            labelColor: const Color(0xFFB7B7B7),
                            valueColor: const Color(0xFF177B43),
                            dividerColor: const Color(0xFFF0F0F0),
                            metrics: [
                              MetricItem(
                                label: 'Walked',
                                value: result?.walkedLabel ?? '5000\nsteps',
                              ),
                              MetricItem(
                                label: 'Time',
                                value: result?.timeLabel ?? '2.5\nhours',
                              ),
                              MetricItem(
                                label: 'Intensity',
                                value: result?.intensityLabel ?? 'Medium\nPace',
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Builder(
                          builder: (btnCtx) => _BottomButton(
                            text: 'Share your progress',
                            outlined: true,
                            icon: Icons.share_outlined,
                            onTap: () {
                              final box = btnCtx.findRenderObject() as RenderBox?;
                              final origin = box != null
                                  ? box.localToGlobal(Offset.zero) & box.size
                                  : null;
                              ShareLinkService.shareChallenge(
                                challengeId: widget.challengeId,
                                challengeName: _challenge?.title ?? 'Challenge',
                                sharePositionOrigin: origin,
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 12),
                        _BottomButton(
                          text: 'Back to Challenge',
                          outlined: false,
                          icon: Icons.home_outlined,
                          onTap: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
      ),
    );
  }
}

class _BottomButton extends StatelessWidget {
  final String text;
  final bool outlined;
  final IconData icon;
  final VoidCallback onTap;

  const _BottomButton({
    required this.text,
    required this.outlined,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: outlined
          ? OutlinedButton.icon(
              onPressed: onTap,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.white, width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
              iconAlignment: IconAlignment.end,
              icon: Icon(icon, color: Colors.white),
              label: Text(
                text,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
          : ElevatedButton.icon(
              onPressed: onTap,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
              iconAlignment: IconAlignment.end,
              icon: Icon(icon, color: const Color(0xFF232323)),
              label: Text(
                text,
                style: const TextStyle(
                  color: Color(0xFF232323),
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
    );
  }
}
