import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure storage that names its own Android file and key prefix. Every secure store of the app is one of these.
///
/// flutter_secure_storage 9 keeps ONE file name and ONE key prefix per Flutter engine (FlutterSecureStorage.java)
/// and replaces them only when a call passes non-empty ones. A store that leaves them out therefore reads, writes
/// and deletes in whichever file the call before it used. Up to v0.26.51 the first token store did: tokens landed
/// in the key vault's file, and a sign-out deleted in one file and checked another ([StoreMigration] cleans up).
///
/// `encryptedSharedPreferences` belongs to the file as well: a call that sets it moves the entries written without
/// it to where only such calls find them. So one file, one setting.
class PinnedSecureStorage extends FlutterSecureStorage {
  const PinnedSecureStorage({required super.aOptions, super.iOptions});

  /// Whether the stores are Android preference files. Tests with a stand-in for the Android plugin replace it.
  static bool Function() onAndroid = isAndroid;
  static bool isAndroid() => !kIsWeb && Platform.isAndroid;

  /// The plugin passes on the options of the platform it runs on; a phone never asks for these. On a Linux test
  /// host with a stand-in for the Android plugin they carry the Android ones.
  @override
  LinuxOptions get lOptions => onAndroid() ? _AndroidOnLinux(aOptions) : super.lOptions;
}

class _AndroidOnLinux extends LinuxOptions {
  const _AndroidOnLinux(this._android);
  final AndroidOptions _android;

  @override
  Map<String, String> toMap() => _android.params;
}

final RegExp _uuid = RegExp(r'^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$');

/// Whether [value] is a device id as the server gives them out. What the key vault stores never looks like one.
bool isServerDeviceId(String? value) => value != null && _uuid.hasMatch(value);
