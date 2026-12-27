import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

typedef _MallocNative = Pointer<Void> Function(IntPtr);
typedef _MallocDart = Pointer<Void> Function(int);
typedef _FreeNative = Void Function(Pointer<Void>);
typedef _FreeDart = void Function(Pointer<Void>);
typedef _IconvOpenNative =
    Pointer<Void> Function(Pointer<Uint8>, Pointer<Uint8>);
typedef _IconvNative =
    IntPtr Function(
      Pointer<Void>,
      Pointer<Pointer<Uint8>>,
      Pointer<IntPtr>,
      Pointer<Pointer<Uint8>>,
      Pointer<IntPtr>,
    );
typedef _IconvDart =
    int Function(
      Pointer<Void>,
      Pointer<Pointer<Uint8>>,
      Pointer<IntPtr>,
      Pointer<Pointer<Uint8>>,
      Pointer<IntPtr>,
    );
typedef _IconvCloseNative = Int32 Function(Pointer<Void>);
typedef _IconvCloseDart = int Function(Pointer<Void>);

/// Decodes GB18030 (a superset of GBK) bytes with the C library's `iconv`.
///
/// Returns `null` on non-Linux platforms, when the conversion module is not
/// installed, or when the input is not valid GB18030.
String? decodeIconvGb18030(List<int> bytes) {
  if (!Platform.isLinux) return null;
  if (bytes.isEmpty) return '';
  if (bytes.length > 0x3FFFFFFF) return null;
  try {
    return _decode(bytes);
  } on Object {
    return null;
  }
}

String? _decode(List<int> bytes) {
  final libc = DynamicLibrary.process();
  final malloc = libc.lookupFunction<_MallocNative, _MallocDart>('malloc');
  final free = libc.lookupFunction<_FreeNative, _FreeDart>('free');
  final iconvOpen = libc.lookupFunction<_IconvOpenNative, _IconvOpenNative>(
    'iconv_open',
  );
  final iconv = libc.lookupFunction<_IconvNative, _IconvDart>('iconv');
  final iconvClose = libc.lookupFunction<_IconvCloseNative, _IconvCloseDart>(
    'iconv_close',
  );

  final allocated = <Pointer<Void>>[];
  Pointer<T> alloc<T extends NativeType>(int size) {
    final ptr = malloc(size);
    if (ptr == nullptr) throw StateError('malloc failed');
    allocated.add(ptr);
    return ptr.cast<T>();
  }

  Pointer<Uint8> cString(String value) {
    final units = ascii.encode(value);
    final ptr = alloc<Uint8>(units.length + 1);
    ptr.asTypedList(units.length + 1)
      ..setAll(0, units)
      ..[units.length] = 0;
    return ptr;
  }

  Pointer<Void>? cd;
  try {
    final opened = iconvOpen(cString('UTF-8'), cString('GB18030'));
    if (opened.address == -1) return null;
    cd = opened;

    final outCapacity = bytes.length * 2 + 4;
    final input = alloc<Uint8>(bytes.length);
    input.asTypedList(bytes.length).setAll(0, bytes);
    final output = alloc<Uint8>(outCapacity);
    final inPtr = alloc<Pointer<Uint8>>(sizeOf<IntPtr>())..value = input;
    final outPtr = alloc<Pointer<Uint8>>(sizeOf<IntPtr>())..value = output;
    final inLeft = alloc<IntPtr>(sizeOf<IntPtr>())..value = bytes.length;
    final outLeft = alloc<IntPtr>(sizeOf<IntPtr>())..value = outCapacity;

    if (iconv(opened, inPtr, inLeft, outPtr, outLeft) == -1 ||
        inLeft.value != 0) {
      return null;
    }
    final written = outCapacity - outLeft.value;
    return utf8.decode(output.asTypedList(written), allowMalformed: false);
  } finally {
    if (cd != null) iconvClose(cd);
    allocated.forEach(free);
  }
}
