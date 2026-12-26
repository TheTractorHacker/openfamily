import 'dart:math';

import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../services/circle_service.dart';
import '../services/e2ee/e2ee_app.dart';
import '../services/e2ee/e2ee_crypto.dart';
import '../services/e2ee/e2ee_service.dart';
import '../services/e2ee/e2ee_vault.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import 'security_widgets.dart';

/// Shows the 24-word recovery phrase once, with a 3-word confirmation quiz.
/// The phrase is never stored, copied to the clipboard, logged or sent: only the
/// recovery PUBLIC key goes to the server. Screenshots are blocked meanwhile.
class RecoverySetupScreen extends StatefulWidget {
  const RecoverySetupScreen({super.key, this.service, this.screenSecurity = const ScreenSecurity(), this.random});
  final E2eeService? service;
  final ScreenSecurity screenSecurity;
  final Random? random;

  @override
  State<RecoverySetupScreen> createState() => _RecoverySetupScreenState();
}

enum _Step { intro, words, quiz, working, done }

class _RecoverySetupScreenState extends State<RecoverySetupScreen> {
  E2eeService get _svc => widget.service ?? E2eeApp.service;
  _Step _step = _Step.intro;
  RecoverySetup? _setup;
  List<String> _words = <String>[];
  List<int> _quiz = <int>[];
  final List<TextEditingController> _answers = List<TextEditingController>.generate(3, (_) => TextEditingController());
  final TextEditingController _pass = TextEditingController();
  bool _usePass = false;
  String? _error;

  @override
  void dispose() {
    widget.screenSecurity.setSecure(false);
    for (final TextEditingController c in _answers) {
      c.dispose();
    }
    _pass.dispose();
    _words = <String>[];
    _setup = null;
    super.dispose();
  }

  Future<void> _show() async {
    await widget.screenSecurity.setSecure(true);
    final RecoverySetup s = _svc.newRecoverySetup();
    final Random r = widget.random ?? Random.secure();
    final List<int> idx = (List<int>.generate(24, (int i) => i)..shuffle(r)).take(3).toList()..sort();
    setState(() {
      _setup = s;
      _words = s.mnemonic.split(' ');
      _quiz = idx;
      _step = _Step.words;
    });
  }

  Future<void> _check() async {
    for (int i = 0; i < 3; i++) {
      if (_answers[i].text.trim().toLowerCase() != _words[_quiz[i]]) {
        setState(() => _error = 'One of the words is wrong. Look at your written copy and try again.');
        return;
      }
    }
    setState(() {
      _step = _Step.working;
      _error = null;
    });
    try {
      await _svc.registerRecovery(_setup!.entropy, passphrase: _usePass ? _pass.text : '');
      await widget.screenSecurity.setSecure(false);
      if (!mounted) return;
      setState(() {
        _step = _Step.done;
        _words = <String>[];
        _setup = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _step = _Step.quiz;
        _error = errorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return DsScreen(
      title: 'Recovery phrase',
      backSize: 46,
      topGap: _step == _Step.words ? 12 : 20,
      listKey: ValueKey<_Step>(_step),
      notice: _error == null || _step != _Step.quiz ? null : DsMessage(_error!, topGap: 0),
      actions: _actions(),
      children: _content(),
    );
  }

  List<Widget> _actions() => switch (_step) {
        _Step.intro => <Widget>[
            DsButton(
              label: 'Show my 24 words',
              onPressed: (_usePass && _pass.text.length < 8 && _pass.text.isNotEmpty) ? null : _show,
            ),
          ],
        _Step.words => <Widget>[
            DsButton(label: 'I wrote them down', onPressed: () => setState(() => _step = _Step.quiz)),
          ],
        _Step.quiz => <Widget>[
            DsButton(label: 'Confirm and finish', onPressed: _check),
            DsButton.secondary(label: 'Show the words again', onPressed: () => setState(() => _step = _Step.words)),
          ],
        _Step.working => const <Widget>[],
        _Step.done => <Widget>[DsButton(label: 'Done', onPressed: () => Navigator.of(context).pop())],
      };

  List<Widget> _content() {
    switch (_step) {
      case _Step.intro:
        return <Widget>[
          const DsTitle('A way back to your encrypted circles'),
          const DsParagraph(
            'If you lose this phone, the 24 words let a new phone read your private circles again. '
            'The words are made on this phone and are shown once. They are never uploaded, never '
            'stored, and the server only receives a public key derived from them.',
          ),
          const DsNotice(
            tone: DsNoticeTone.warning,
            icon: OrbIcons.warningSlim,
            message: 'Anyone who finds the words (and your passphrase, if you set one) can take over your '
                'encrypted identity. Keep them on paper, somewhere private. If you lose every phone AND '
                'the words, your encrypted data cannot be recovered by anyone, including the server operator.',
          ),
          DsCard(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.s14),
            child: ToggleHead(
              title: 'Add an optional passphrase',
              subtitle: 'A second secret you must remember. Slower to unlock on purpose.',
              titleSize: 14,
              value: _usePass,
              onChanged: (bool v) => setState(() => _usePass = v),
            ),
          ),
          if (_usePass)
            DsTextField(
              controller: _pass,
              label: 'Passphrase',
              obscure: true,
              helper: 'At least 8 characters. Use letters and digits; you will need it exactly as typed.',
              onChanged: (_) => setState(() {}),
            ),
        ];
      case _Step.words:
        return <Widget>[
          DsTitle('Write these 24 words down, in order', style: AppType.title.copyWith(fontSize: 18)),
          const DsNotice(
            tone: DsNoticeTone.warning,
            icon: OrbIcons.warningSlim,
            message: 'Screenshots are blocked on this screen. Do not photograph it or type it into a note app.',
          ),
          _WordGrid(_words),
        ];
      case _Step.quiz:
        return <Widget>[
          const DsTitle('Check your copy'),
          const DsParagraph('Type the words below from your written copy. This proves you can read it back.'),
          for (int i = 0; i < 3; i++)
            DsTextField(
              key: Key('quiz-$i'),
              controller: _answers[i],
              label: 'Word number ${_quiz[i] + 1}',
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: i < 2 ? TextInputAction.next : TextInputAction.done,
            ),
        ];
      case _Step.working:
        return const <Widget>[Center(child: Padding(padding: EdgeInsets.all(AppSpace.xxl), child: CircularProgressIndicator()))];
      case _Step.done:
        return const <Widget>[
          DoneBlock(
            title: 'Recovery phrase set',
            message: 'Your private circles\' keys are now also sealed to your recovery key. The words were not saved on this phone.',
          ),
        ];
    }
  }
}

/// The numbered words in columns, read downwards: three columns, fewer with large text.
class _WordGrid extends StatelessWidget {
  const _WordGrid(this.words);
  final List<String> words;

  @override
  Widget build(BuildContext context) {
    final double scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final int columns = scale > 1.8 ? 1 : (scale > 1.2 ? 2 : 3);
    final int rows = (words.length / columns).ceil();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int col = 0; col < columns; col++) ...<Widget>[
          if (col > 0) const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int i = col * rows; i < (col + 1) * rows && i < words.length; i++) ...<Widget>[
                  if (i > col * rows) const SizedBox(height: 6),
                  _word(context, i, scale),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _word(BuildContext context, int i, double scale) {
    final DsColors c = DsColors.of(context);
    return MergeSemantics(
      child: Container(
        key: Key('word-$i'),
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.s10),
        decoration: BoxDecoration(
          color: DsSurface.controlFill(context),
          border: Border.all(color: c.borderStrong),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 16 * scale,
              child: Text('${i + 1}', style: AppType.helper.copyWith(fontSize: 11, height: AppType.normalLine, color: c.muted)),
            ),
            const SizedBox(width: 6),
            Expanded(
              // The longest words are 8 letters: shrink those that do not fit, never cut one off.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(words[i], style: AppType.text.copyWith(height: AppType.normalLine, fontWeight: FontWeight.w600, color: c.text)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Restores a new phone from the 24 words (+ optional passphrase).
class RestoreScreen extends StatefulWidget {
  const RestoreScreen({super.key, this.service, this.circles, this.screenSecurity = const ScreenSecurity()});
  final E2eeService? service;
  final CircleService? circles;
  final ScreenSecurity screenSecurity;

  @override
  State<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends State<RestoreScreen> {
  E2eeService get _svc => widget.service ?? E2eeApp.service;
  CircleService get _circles => widget.circles ?? CircleService.instance;
  final TextEditingController _phrase = TextEditingController();
  final TextEditingController _pass = TextEditingController();
  bool _busy = false;
  String? _error;
  RestoreResult? _done;

  @override
  void initState() {
    super.initState();
    widget.screenSecurity.setSecure(true);
  }

  @override
  void dispose() {
    _phrase.clear();
    _pass.clear();
    _phrase.dispose();
    _pass.dispose();
    widget.screenSecurity.setSecure(false);
    super.dispose();
  }

  Future<void> _restore() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final List<Circle> cs = await _circles.listCircles();
      final RestoreResult r = await _svc.restoreFromPhrase(_phrase.text,
          passphrase: _pass.text, circleIds: cs.map((Circle c) => c.id).toList());
      _phrase.clear();
      _pass.clear();
      if (mounted) setState(() => _done = r);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is E2eeFormatException ? e.message : (e is E2eeAuthException ? e.message : errorText(e)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final RestoreResult? d = _done;
    if (d != null) {
      return DsScreen(
        title: 'Restore',
        backSize: 46,
        topGap: 20,
        actions: <Widget>[DsButton(label: 'Done', onPressed: () => Navigator.of(context).pop())],
        children: <Widget>[
          DoneBlock(
            title: 'Restored ${d.keysRecovered} circle key${d.keysRecovered == 1 ? '' : 's'}',
            message: 'This phone is registered and signed by your recovery key. Because the words were typed on a new phone, ask a circle admin to publish a new circle key (epoch) from the circle\'s encryption screen. The old phone, if lost, should be revoked.',
          ),
          if (d.failedCircles.isNotEmpty)
            DsNotice(tone: DsNoticeTone.warning, icon: OrbIcons.warningSlim, message: 'Could not restore ${d.failedCircles.length} circle(s).'),
        ],
      );
    }
    return DsScreen(
      title: 'Restore',
      backSize: 46,
      topGap: 20,
      notice: _error == null ? null : DsMessage(_error!, key: const Key('restore-error'), topGap: 0),
      actions: <Widget>[
        DsButton(label: _busy ? 'Restoring... this can take a few seconds' : 'Restore', onPressed: _busy ? null : _restore),
      ],
      children: <Widget>[
        const DsTitle('Restore from recovery phrase'),
        const DsParagraph('Type your 24 words separated by spaces. The words stay in this screen\'s memory only and are cleared afterwards.'),
        DsTextField(
          fieldKey: const Key('restore-phrase'),
          controller: _phrase,
          label: 'Recovery phrase',
          minLines: 6,
          maxLines: 6,
          vertical: AppSpace.s14,
          style: const TextStyle(height: 22 / 15),
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.visiblePassword,
        ),
        DsTextField(
          controller: _pass,
          label: 'Passphrase (only if you set one)',
          obscure: true,
        ),
      ],
    );
  }
}
