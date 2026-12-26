import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/chat_message.dart';
import '../services/chat_service.dart';
import '../theme/app_theme.dart';
import '../utils/member_status.dart' show formatClock;
import '../utils/self_label.dart';
import '../widgets/ds/ds.dart';
import '../widgets/safety_kit.dart';

/// Family chat for one circle: the message list (newest at the bottom), a
/// composer, and live delivery from the shared WebSocket.
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.circleId,
    required this.circleName,
    this.service,
    this.incoming,
    this.reads,
    this.picker,
    this.edits,
    this.deletes,
    this.reconnects,
    this.isAdmin = false,
  });

  final String circleId;
  final String circleName;

  /// Overrides [ChatService.instance] (tests).
  final ChatService? service;

  /// Overrides [ChatEvents.incoming] (tests).
  final Stream<ChatMessage>? incoming;

  /// Overrides [ChatEvents.reads] (tests).
  final Stream<(String, ChatReader)>? reads;

  /// Overrides the photo picker (tests): returns JPEG/PNG bytes or null.
  final Future<Uint8List?> Function(ImageSource source)? picker;

  /// Overrides [ChatEvents.edits] / [ChatEvents.deletes] /
  /// [ChatEvents.reconnects] (tests).
  final Stream<ChatMessage>? edits;
  final Stream<(String, String)>? deletes;
  final Stream<void>? reconnects;

  /// Circle admins may delete anyone's message (moderation).
  final bool isAdmin;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _text = TextEditingController();
  final ScrollController _scroll = ScrollController();

  /// Newest first (matches a reversed ListView).
  final List<ChatMessage> _messages = <ChatMessage>[];
  final Set<String> _ids = <String>{};
  StreamSubscription<ChatMessage>? _sub;
  StreamSubscription<(String, ChatReader)>? _readSub;
  StreamSubscription<ChatMessage>? _editSub;
  StreamSubscription<(String, String)>? _delSub;
  StreamSubscription<void>? _reconnectSub;
  StreamSubscription<(String, ChatMessage)>? _deliveredSub;
  String? _clientId;
  String? _clientIdBody;
  ChatMessage? _editing;
  final Map<String, ChatReader> _readers = <String, ChatReader>{};
  final Map<String, Future<Uint8List>> _photos = <String, Future<Uint8List>>{};
  String? _me;
  int? _nextBefore;
  bool _loading = true;
  bool _loadingMore = false;
  bool _sending = false;
  String? _error;
  String? _sendError;
  ChatCircleInfo _info = const ChatCircleInfo();

  ChatService get _svc => widget.service ?? ChatService.instance;

  @override
  void initState() {
    super.initState();
    ChatEvents.viewingCircleId = widget.circleId;
    _sub = (widget.incoming ?? ChatEvents.incoming).listen(_onIncoming);
    _readSub = (widget.reads ?? ChatEvents.reads).listen(((String, ChatReader) e) {
      if (e.$1 != widget.circleId || !mounted) return;
      final ChatReader? old = _readers[e.$2.userId];
      if (old != null && old.lastSeq >= e.$2.lastSeq) return;
      setState(() => _readers[e.$2.userId] = e.$2);
    });
    _editSub = (widget.edits ?? ChatEvents.edits).listen((ChatMessage m) {
      if (m.circleId != widget.circleId || !mounted) return;
      _replace(m);
    });
    _delSub = (widget.deletes ?? ChatEvents.deletes).listen(((String, String) e) {
      if (e.$1 != widget.circleId || !mounted) return;
      _remove(e.$2);
    });
    _reconnectSub =
        (widget.reconnects ?? ChatEvents.reconnects).listen((_) => _catchUp());
    _deliveredSub = ChatEvents.localDelivered.listen(((String, ChatMessage) e) {
      if (e.$2.circleId != widget.circleId || !mounted) return;
      // A message that waited on the phone reached the server: swap the bubble for the stored one.
      _remove('local:${e.$1}');
      setState(() => _addAll(<ChatMessage>[e.$2]));
    });
    _scroll.addListener(_onScroll);
    _text.addListener(() => setState(() {}));
    unawaited(_load());
  }

  @override
  void dispose() {
    if (ChatEvents.viewingCircleId == widget.circleId) {
      ChatEvents.viewingCircleId = null;
    }
    _sub?.cancel();
    _readSub?.cancel();
    _editSub?.cancel();
    _delSub?.cancel();
    _reconnectSub?.cancel();
    _deliveredSub?.cancel();
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final String me = await _svc.myUserId();
      final ChatPage page = await _svc.messages(widget.circleId);
      ChatCircleInfo info = const ChatCircleInfo();
      try {
        final ChatProtection? prot = protectionOf(_svc);
        if (prot != null) info = await prot.info(widget.circleId);
      } catch (_) {
        // The banner is informational; the chat itself still works.
      }
      if (!mounted) return;
      setState(() {
        _info = info;
        _me = me;
        ChatEvents.selfUserId = me;
        _messages.clear();
        _ids.clear();
        _addAll(page.messages);
        _nextBefore = page.nextBefore;
        _readers
          ..clear()
          ..addEntries(page.readers
              .map((ChatReader r) => MapEntry<String, ChatReader>(r.userId, r)));
        _loading = false;
      });
      unawaited(_markRead());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = describeChatError(e).message;
      });
    }
  }

  void _addAll(Iterable<ChatMessage> msgs) {
    for (final ChatMessage m in msgs) {
      if (_ids.add(m.id)) _messages.add(m);
    }
    _messages.sort((ChatMessage a, ChatMessage b) => b.seq.compareTo(a.seq));
  }

  Future<void> _markRead() async {
    try {
      await _svc.markRead(widget.circleId);
    } catch (_) {
      // The badge corrects itself on the next refresh.
    }
    await ChatEvents.refreshUnread();
  }

  void _replace(ChatMessage m) {
    final int i = _messages.indexWhere((ChatMessage x) => x.id == m.id);
    if (i < 0) return;
    setState(() {
      _messages[i] = m;
      _messages.sort((ChatMessage a, ChatMessage b) => b.seq.compareTo(a.seq));
    });
  }

  void _remove(String id) {
    if (!_ids.remove(id)) return;
    setState(() => _messages.removeWhere((ChatMessage x) => x.id == id));
  }

  /// After the socket (re)connects, fetch whatever arrived while it was down.
  Future<void> _catchUp() async {
    if (_loading || _error != null || !mounted) return;
    try {
      final int newest = _messages.isEmpty ? 0 : _messages.first.seq;
      final ChatPage page = await _svc.messages(widget.circleId, after: newest);
      if (!mounted) return;
      final bool fresh = page.messages.any((ChatMessage m) => !_ids.contains(m.id));
      setState(() {
        _addAll(page.messages);
        for (final ChatReader r in page.readers) {
          _readers[r.userId] = r;
        }
      });
      if (fresh) unawaited(_markRead());
    } catch (_) {
      // The next reconnect or reopening the chat retries.
    }
  }

  void _onIncoming(ChatMessage m) {
    if (m.circleId != widget.circleId || !_ids.add(m.id)) return;
    setState(() {
      _messages.add(m);
      _messages.sort((ChatMessage a, ChatMessage b) => b.seq.compareTo(a.seq));
    });
    if (m.senderId != _me) unawaited(_markRead());
  }

  void _onScroll() {
    if (_nextBefore != null &&
        !_loadingMore &&
        _scroll.position.pixels >= _scroll.position.maxScrollExtent - 200) {
      unawaited(_loadMore());
    }
  }

  Future<void> _loadMore() async {
    final int? cursor = _nextBefore;
    if (cursor == null) return;
    setState(() => _loadingMore = true);
    try {
      final ChatPage page =
          await _svc.messages(widget.circleId, before: cursor);
      if (!mounted) return;
      setState(() {
        _addAll(page.messages);
        _nextBefore = page.nextBefore;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  bool get _canSend =>
      !_sending &&
      _text.text.trim().isNotEmpty &&
      _text.text.characters.length <= kMaxChatLength;

  Future<void> _send() async {
    final String body = _text.text.trim();
    if (body.isEmpty || _sending) return;
    final ChatMessage? editing = _editing;
    // A retry of the same text reuses its client id so the server cannot
    // store it twice if the first attempt got through.
    if (_clientId == null || _clientIdBody != body) {
      _clientId = '${DateTime.now().microsecondsSinceEpoch}-${body.hashCode}';
      _clientIdBody = body;
    }
    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      if (editing != null) {
        final ChatMessage upd =
            await _svc.edit(widget.circleId, editing.id, body);
        if (!mounted) return;
        setState(() {
          _sending = false;
          _editing = null;
          _text.clear();
        });
        _replace(upd);
        return;
      }
      final ChatMessage sent =
          await _svc.send(widget.circleId, body, clientId: _clientId);
      if (!mounted) return;
      setState(() {
        _sending = false;
        _clientId = null;
        _text.clear();
        _addAll(<ChatMessage>[sent]);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _sendError = describeChatError(e).message; // draft is kept
      });
    }
  }

  void _messageActions(ChatMessage m) {
    final bool mine = m.senderId == _me;
    if (m.sendState == ChatSendState.failed && mine) {
      unawaited(_retry(m));
      return;
    }
    if (!mine && !widget.isAdmin) return;
    final String time = formatClock(m.createdAt);
    showDsSheet<void>(
      context,
      builder: (BuildContext ctx) {
        final DsColors c = DsColors.of(ctx);
        return DsSheet(
          children: <Widget>[
            // Which message the actions are for.
            DecoratedBox(
              decoration: BoxDecoration(color: c.raised, borderRadius: BorderRadius.circular(AppRadius.button)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.s14, vertical: AppSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      dsMeta(<String>[mine ? 'Your message' : 'Message from ${m.senderName}', time]),
                      style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted),
                    ),
                    const SizedBox(height: AppSpace.xxs),
                    Text(
                      m.body.isEmpty ? 'Photo' : m.body,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.body.copyWith(
                        height: AppType.normalLine,
                        fontWeight: FontWeight.w400,
                        color: c.text,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SheetRows(
              children: <Widget>[
                if (mine && !m.legacy)
                  DsListRow(
                    key: const Key('chat-action-edit'),
                    leading: DsIconTile(OrbIcons.pencilPlain, size: 40, color: c.accentInk),
                    title: 'Edit',
                    onTap: () {
                      Navigator.pop(ctx);
                      setState(() {
                        _editing = m;
                        _sendError = null;
                        _text.text = m.body;
                        _text.selection =
                            TextSelection.collapsed(offset: m.body.length);
                      });
                    },
                  ),
                DsListRow(
                  key: const Key('chat-action-delete'),
                  leading: const DsIconTile(OrbIcons.trash, size: 40, tone: DsTileTone.danger),
                  title: mine ? 'Delete' : 'Delete (admin)',
                  subtitle: 'Removed for everyone in this circle. We ask you to confirm first.',
                  destructive: true,
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(_confirmDelete(m));
                  },
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> _retry(ChatMessage m) async {
    try {
      await protectionOf(_svc)?.retry(widget.circleId, m.id);
      if (mounted) {
        _replace(ChatMessage(
            id: m.id, seq: m.seq, circleId: m.circleId, senderId: m.senderId, senderName: m.senderName, body: m.body,
            createdAt: m.createdAt, hasImage: m.hasImage, editedAt: m.editedAt, encrypted: true, sendState: ChatSendState.sending));
      }
    } catch (e) {
      if (mounted) setState(() => _sendError = describeChatError(e).message);
    }
  }

  Future<void> _deleteLegacy() async {
    final bool yes = await confirmDialog(
      context,
      title: 'Delete old unencrypted messages?',
      message: 'Messages written before this circle was encrypted are still stored readable on the server. '
          'This removes all of them for everyone. New encrypted messages are not affected.',
      confirmLabel: 'Delete',
      confirmKey: const Key('chat-legacy-confirm'),
      destructive: true,
    );
    if (!yes || !mounted) return;
    try {
      await protectionOf(_svc)?.deleteLegacyHistory(widget.circleId);
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((ChatMessage x) => x.legacy);
        _ids.removeWhere((String id) => !_messages.any((ChatMessage x) => x.id == id));
        _info = ChatCircleInfo(
            encrypted: _info.encrypted, waitingForKey: _info.waitingForKey, outdatedMembers: _info.outdatedMembers);
      });
    } catch (e) {
      if (mounted) setState(() => _sendError = describeChatError(e).message);
    }
  }

  Widget _banner(BuildContext context) {
    final DsColors c = DsColors.of(context);
    const EdgeInsets above = EdgeInsets.only(top: AppSpace.xs);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.s14, vertical: AppSpace.s10),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(AppRadius.button),
        border: Border.all(color: c.border),
      ),
      child: DefaultTextStyle.merge(
        style: AppType.helper.copyWith(height: 1.5, color: c.textSecondary),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Row(children: <Widget>[
            Icon(OrbIcons.lockSmall, size: 16, color: c.accentInk),
            const SizedBox(width: AppSpace.sm),
            const Expanded(
              child: Text('Encrypted. Only people in this circle can read this.',
                  key: Key('chat-encrypted-banner')),
            ),
          ]),
          if (_info.waitingForKey)
            const Padding(
              padding: above,
              child: Text('Waiting for the circle key. Messages will appear once this phone has it.',
                  key: Key('chat-waiting-key')),
            ),
          for (final String n in _info.outdatedMembers)
            Padding(
              padding: above,
              child: Text('$n needs to update Orbitly to read encrypted chat.', key: Key('chat-outdated-$n')),
            ),
          if (_info.hasLegacyHistory)
            Padding(
              padding: above,
              child: Builder(builder: (BuildContext context) {
                final Widget note = Text('Older messages were sent before encryption and are marked.',
                    key: const Key('chat-legacy-note'), style: TextStyle(color: c.muted));
                if (!widget.isAdmin) return note;
                final Widget delete = DsPillButton.text(
                  key: const Key('chat-legacy-delete'),
                  label: 'Delete them',
                  fontSize: 13,
                  padding: AppSpace.xs,
                  color: c.dangerLink,
                  onPressed: _deleteLegacy,
                );
                // Next to the words, or under them when the text is large.
                return MediaQuery.textScalerOf(context).scale(10) > 14
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[note, delete])
                    : Row(children: <Widget>[Expanded(child: note), const SizedBox(width: AppSpace.sm), delete]);
              }),
            ),
        ]),
      ),
    );
  }

  Future<void> _confirmDelete(ChatMessage m) async {
    final bool yes = await confirmDialog(
      context,
      title: 'Delete message?',
      message: 'It is removed for everyone in this circle.',
      confirmLabel: 'Delete',
      confirmKey: const Key('chat-delete-confirm'),
      destructive: true,
    );
    if (!yes || !mounted) return;
    try {
      await _svc.delete(widget.circleId, m.id);
      if (mounted) _remove(m.id);
    } catch (e) {
      if (mounted) setState(() => _sendError = describeChatError(e).message);
    }
  }

  Future<Uint8List?> _pick(ImageSource source) async {
    if (widget.picker != null) return widget.picker!(source);
    // image_picker downsizes to ~1600px and re-encodes as JPEG (which also
    // drops EXIF/GPS); the server re-encodes again regardless.
    final XFile? f = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
      requestFullMetadata: false,
    );
    if (f == null) return null;
    return f.readAsBytes();
  }

  Future<void> _sendPhoto(ImageSource source) async {
    if (_sending) return;
    try {
      final Uint8List? bytes = await _pick(source);
      if (bytes == null || bytes.isEmpty || !mounted) return;
      if (bytes.length > 5 * 1024 * 1024) {
        setState(() => _sendError = 'That photo is too large (max 5 MB).');
        return;
      }
      setState(() {
        _sending = true;
        _sendError = null;
      });
      final ChatMessage sent = await _svc.sendPhoto(widget.circleId, bytes);
      if (!mounted) return;
      _photos[sent.id] = Future<Uint8List>.value(bytes);
      setState(() {
        _sending = false;
        _addAll(<ChatMessage>[sent]);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _sendError = describeChatError(e).message;
      });
    }
  }

  void _attachMenu() {
    showDsSheet<void>(
      context,
      builder: (BuildContext ctx) {
        final DsColors c = DsColors.of(ctx);
        Widget source(Key key, IconData icon, String title, ImageSource from) => DsListRow(
              key: key,
              leading: DsIconTile(icon, size: 40, color: c.accentInk),
              title: title,
              subtitleWidget: kTitleOnly,
              chevron: true,
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_sendPhoto(from));
              },
            );
        return DsSheet(
          children: <Widget>[
            const SheetTitle('Send a photo'),
            SheetRows(
              children: <Widget>[
                source(const Key('chat-attach-gallery'), OrbIcons.image, 'Choose from gallery', ImageSource.gallery),
                source(const Key('chat-attach-camera'), OrbIcons.camera, 'Take a photo', ImageSource.camera),
              ],
            ),
            const BodyText.note('Up to 5 MB. The photo is sent as soon as you pick it.'),
          ],
        );
      },
    );
  }

  Future<Uint8List> _photoBytes(String id) => _photos.putIfAbsent(
      id,
      () => _svc.photo(widget.circleId, id).catchError((Object e) {
            _photos.remove(id);
            throw e;
          }));

  @override
  Widget build(BuildContext context) {
    // Over the keyboard the composer sits close to it.
    final double bottom = MediaQuery.viewInsetsOf(context).bottom > 0 ? AppSpace.sm : AppSpace.xl;
    return DsScreen(
      title: widget.circleName,
      body: Builder(
        builder: (BuildContext context) => Padding(
          padding: EdgeInsets.fromLTRB(AppSpace.gutter, AppSpace.s10, AppSpace.gutter, dsPageBottom(context, bottom)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_info.encrypted) _banner(context),
              Expanded(child: _body()),
              const SizedBox(height: 11),
              if (_sendError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.s10),
                  child: DsNotice(
                    key: const Key('chat-send-error'),
                    tone: DsNoticeTone.danger,
                    live: true,
                    message: _sendError!,
                  ),
                ),
              _composer(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return DsErrorState(message: _error!, onRetry: _load);
    }
    if (_messages.isEmpty) {
      return const DsEmptyState(
        icon: OrbIcons.chat,
        title: 'No messages yet',
        message: 'Say hello to your circle.',
      );
    }
    final TextStyle small = AppType.helper.copyWith(height: AppType.normalLine, color: DsColors.of(context).muted);
    return ListView.builder(
      key: const Key('chat-list'),
      controller: _scroll,
      reverse: true,
      padding: EdgeInsets.zero,
      itemCount: _messages.length,
      itemBuilder: (BuildContext context, int i) {
        final ChatMessage m = _messages[i];
        final ChatMessage? older = i + 1 < _messages.length ? _messages[i + 1] : null;
        // Older neighbour (next index) decides grouping and the day header.
        final bool sameAsOlder = older != null &&
            older.senderId == m.senderId &&
            _sameDay(older.createdAt, m.createdAt);
        final bool newDay = older == null || !_sameDay(older.createdAt, m.createdAt);
        final bool mine = m.senderId == _me;
        String? seen;
        if (mine && _me != null && identical(m, _lastMine)) {
          seen = seenByLabel(_readers.values, m, _me!);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (newDay)
              Padding(
                padding: const EdgeInsets.only(top: AppSpace.md, bottom: 6),
                child: Center(
                  child: Text(
                    chatDayLabel(m.createdAt),
                    key: Key('chat-day-${m.seq}'),
                    style: small,
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.only(top: newDay ? 0 : (sameAsOlder ? AppSpace.xs : AppSpace.md)),
              child: _Bubble(
                message: m,
                mine: mine,
                showName: !sameAsOlder,
                onLongPress: () => _messageActions(m),
                onRetry: m.sendState == ChatSendState.failed ? () => _retry(m) : null,
                photo: m.hasImage ? _photoBytes(m.id) : null,
              ),
            ),
            if (seen != null)
              Padding(
                padding: const EdgeInsets.only(right: AppSpace.xs, top: AppSpace.xs),
                child: Text(
                  seen,
                  key: const Key('chat-seen'),
                  textAlign: TextAlign.right,
                  style: small.copyWith(fontSize: 11),
                ),
              ),
          ],
        );
      },
    );
  }

  /// The newest message sent by this user (the one that shows "Seen by").
  ChatMessage? get _lastMine {
    for (final ChatMessage m in _messages) {
      if (m.senderId == _me) return m;
    }
    return null;
  }

  Widget _composer(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final int len = _text.text.characters.length;
    final bool tooLong = len > kMaxChatLength;
    return Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
      if (_editing != null)
        Row(
          key: const Key('chat-editing'),
          children: <Widget>[
            const SizedBox(width: AppSpace.md),
            Icon(OrbIcons.pencilPlain, size: 18, color: c.accentInk),
            const SizedBox(width: AppSpace.s10),
            Expanded(child: Text('Editing message', style: AppType.label.copyWith(color: c.textSecondary))),
            DsIconButton(
              key: const Key('chat-editing-cancel'),
              tooltip: 'Cancel editing',
              icon: OrbIcons.close,
              plain: true,
              onPressed: () => setState(() {
                _editing = null;
                _text.clear();
              }),
            ),
          ],
        ),
      const SizedBox(height: AppSpace.xs),
      _composerRow(context, c, len, tooLong),
    ]);
  }

  Widget _composerRow(BuildContext context, DsColors c, int len, bool tooLong) {
    OutlineInputBorder line(Color color) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(24),
          borderSide: BorderSide(color: color),
        );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        Padding(
          // 44 dp next to the 48 dp field.
          padding: const EdgeInsets.only(bottom: 2),
          child: DsIconButton(
            key: const Key('chat-attach'),
            tooltip: 'Send a photo',
            icon: OrbIcons.image,
            onPressed: _sending || _editing != null ? null : _attachMenu,
          ),
        ),
        const SizedBox(width: AppSpace.sm),
        Expanded(
          child: TextField(
            key: const Key('chat-input'),
            controller: _text,
            minLines: 1,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            style: AppType.body.copyWith(fontWeight: FontWeight.w400, color: c.text),
            decoration: InputDecoration(
              hintText: 'Message',
              errorText: tooLong
                  ? 'Too long ($len/$kMaxChatLength)'
                  : null,
              isDense: true,
              filled: true,
              fillColor: c.card,
              border: line(c.borderStrong),
              enabledBorder: line(c.borderStrong),
              focusedBorder: line(c.accentInk),
              // 48 dp with one line; Material adds 4 dp of its own at each side.
              contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: AppSpace.s14),
            ),
          ),
        ),
        const SizedBox(width: AppSpace.sm),
        IconButton(
          key: const Key('chat-send'),
          tooltip: _editing != null ? 'Save edit' : 'Send',
          style: IconButton.styleFrom(
            fixedSize: const Size.square(48),
            minimumSize: const Size.square(48),
            padding: EdgeInsets.zero,
            shape: const CircleBorder(),
            backgroundColor: c.accent,
            foregroundColor: c.onAccent,
            disabledBackgroundColor: c.selected,
            disabledForegroundColor: c.faint,
          ),
          onPressed: _canSend ? _send : null,
          icon: const Icon(OrbIcons.send, size: 20),
        ),
      ],
    );
  }
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// 'Today' / 'Yesterday' / 'Mar 4' for a day separator.
String chatDayLabel(DateTime d, [DateTime? now]) => dayLabel(d, now: now);

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    required this.mine,
    required this.showName,
    this.photo,
    this.onLongPress,
    this.onRetry,
  });

  final VoidCallback? onLongPress;
  final VoidCallback? onRetry;
  final ChatMessage message;
  final bool mine;
  final bool showName;
  final Future<Uint8List>? photo;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    // My own bubbles are a dark wash of the accent on the page (a light one on paper).
    final Color bg = mine
        ? (c.isDark
            ? Color.alphaBlend(c.accent.withValues(alpha: 0.216), c.page)
            : Color.alphaBlend(c.accent.withValues(alpha: 0.28), c.card))
        : (c.isDark ? c.raised : c.card);
    final Color quiet = !mine
        ? c.muted
        : c.isDark
            ? Color.lerp(c.textSecondary, c.accentInk, 0.3)!
            : c.textSecondary;
    final Color person = DsColors.person(message.senderId);
    final TextStyle meta = AppType.caption.copyWith(height: AppType.normalLine, color: quiet);
    final String time = formatClock(message.createdAt);
    final String who = mine ? (message.senderName == 'You' ? 'You' : selfLabel(message.senderName)) : message.senderName;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Semantics(
        container: true,
        label: '$who, ${message.hasImage ? 'photo, ' : ''}${message.body}, '
            '$time${message.editedAt != null ? ', edited' : ''}',
        onLongPress: onLongPress,
        excludeSemantics: true,
        child: GestureDetector(
          onLongPress: onLongPress,
          child: Container(
            constraints: BoxConstraints(
              // 280 on a phone, wider where there is room or when the text is large.
              maxWidth: math.max<double>(
                280,
                MediaQuery.sizeOf(context).width * (MediaQuery.textScalerOf(context).scale(10) > 13 ? 0.84 : 0.72),
              ).clamp(0, 440),
            ),
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(18)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (!mine && showName)
                  Text(
                    message.senderName,
                    style: AppType.label.copyWith(
                      height: AppType.normalLine,
                      color: c.isDark ? person : Color.lerp(person, Colors.black, 0.6),
                    ),
                  ),
                if (photo != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
                    child: _PhotoThumb(photo: photo!),
                  ),
                if (message.body.isNotEmpty)
                  Text(
                    message.body,
                    style: AppType.body.copyWith(height: 1.4, fontWeight: FontWeight.w400, color: c.text),
                  ),
                const SizedBox(height: AppSpace.xxs),
                Text(
                  dsMeta(<String>[
                    time,
                    if (message.editedAt != null) 'edited',
                    if (message.sendState == ChatSendState.sending)
                      message.id.startsWith('local:') ? 'waiting to send' : 'sending',
                  ]),
                  key: message.sendState == ChatSendState.sending ? const Key('chat-sending') : null,
                  style: meta,
                ),
                if (message.legacy)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.xxs),
                    child: Text('Sent before encryption', key: const Key('chat-legacy-label'), style: meta),
                  ),
                if (message.sendState == ChatSendState.failed)
                  GestureDetector(
                    key: const Key('chat-retry'),
                    onTap: onRetry,
                    child: Text(
                      'Not sent. Tap to try again.',
                      style: meta.copyWith(color: c.dangerLink, fontWeight: FontWeight.w600),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A photo in a bubble: 200 dp wide in its own shape, between a wide strip and a tall portrait.
class _PhotoThumb extends StatelessWidget {
  const _PhotoThumb({required this.photo});

  static const double _width = 200;
  static const double _minHeight = 104;
  static const double _maxHeight = 260;

  final Future<Uint8List> photo;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: photo,
      builder: (BuildContext context, AsyncSnapshot<Uint8List> snap) {
        final Widget child;
        if (snap.hasData) {
          child = GestureDetector(
            key: const Key('chat-photo'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => _PhotoViewer(bytes: snap.data!),
            )),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: _minHeight, maxHeight: _maxHeight),
              child: Image.memory(snap.data!, width: _width, fit: BoxFit.cover, cacheWidth: 600),
            ),
          );
        } else {
          child = SizedBox(
            width: _width,
            height: _minHeight,
            child: Center(
              child: snap.hasError
                  ? Icon(OrbIcons.image, color: DsColors.of(context).faint, semanticLabel: 'Photo could not be loaded')
                  : const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          );
        }
        return ClipRRect(borderRadius: BorderRadius.circular(AppRadius.md), child: child);
      },
    );
  }
}

class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.bytes});

  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    // Always dark: the light theme's back tile is white, and so is the arrow on this black page.
    return Theme(
      data: buildDarkTheme(),
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
        ),
        body: Center(
          child: InteractiveViewer(
            maxScale: 5,
            child: Image.memory(bytes, key: const Key('chat-photo-full')),
          ),
        ),
      ),
    );
  }
}
