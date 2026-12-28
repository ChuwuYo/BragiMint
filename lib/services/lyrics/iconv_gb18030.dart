import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

typedef _MallocNative = Pointer<Void> Function(Size);
typedef _MallocDart = Pointer<Void> Function(int);
typedef _FreeNative = Void Function(Pointer<Void>);
typedef _FreeDart = void Function(Pointer<Void>);
typedef _IconvOpenNative =
    Pointer<Void> Function(Pointer<Uint8>, Pointer<Uint8>);
typedef _IconvNative =
    Size Function(
      Pointer<Void>,
      Pointer<Pointer<Uint8>>,
      Pointer<Size>,
      Pointer<Pointer<Uint8>>,
      Pointer<Size>,
    );
typedef _IconvDart =
    int Function(
      Pointer<Void>,
      Pointer<Pointer<Uint8>>,
      Pointer<Size>,
      Pointer<Pointer<Uint8>>,
      Pointer<Size>,
    );
typedef _IconvCloseNative = Int32 Function(Pointer<Void>);
typedef _IconvCloseDart = int Function(Pointer<Void>);

/// Decodes GB18030 (a superset of GBK) bytes with the C library's `iconv`.
///
/// Returns `null` on non-Linux platforms, when the conversion module is not
/// installed, or when [allowMalformed] is `false` and the input contains an
/// invalid GB18030 sequence.
String? decodeIconvGb18030(List<int> bytes, {bool allowMalformed = true}) {
  if (!Platform.isLinux) return null;
  if (bytes.isEmpty) return '';
  if (bytes.length > 0x2AAAAAAA) return null;
  try {
    return _decode(bytes, allowMalformed: allowMalformed);
  } on Object {
    return null;
  }
}

String? _decode(List<int> bytes, {required bool allowMalformed}) {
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

    // Allocate 3 bytes per input byte so even worst-case replacement of every
    // invalid byte with U+FFFD (EF BF BD) fits without hitting E2BIG.
    final outCapacity = bytes.length * 3 + 4;
    final input = alloc<Uint8>(bytes.length);
    input.asTypedList(bytes.length).setAll(0, bytes);
    final output = alloc<Uint8>(outCapacity);
    final inPtr = alloc<Pointer<Uint8>>(sizeOf<Pointer<Uint8>>())
      ..value = input;
    final outPtr = alloc<Pointer<Uint8>>(sizeOf<Pointer<Uint8>>())
      ..value = output;
    final inLeft = alloc<Size>(sizeOf<Size>())..value = bytes.length;
    final outLeft = alloc<Size>(sizeOf<Size>())..value = outCapacity;

    while (inLeft.value > 0) {
      final result = iconv(opened, inPtr, inLeft, outPtr, outLeft);
      if (result != -1) {
        break;
      }
      if (!allowMalformed || inLeft.value == 0 || outLeft.value < 3) {
        return null;
      }
      // Replace the unconvertible byte with U+FFFD and continue decoding.
      outPtr.value.asTypedList(3).setAll(0, const [0xEF, 0xBF, 0xBD]);
      outPtr.value = Pointer.fromAddress(outPtr.value.address + 3);
      outLeft.value -= 3;
      inPtr.value = Pointer.fromAddress(inPtr.value.address + 1);
      inLeft.value -= 1;
    }
    if (inLeft.value != 0) {
      return null;
    }
    final written = outCapacity - outLeft.value;
    return utf8.decode(output.asTypedList(written), allowMalformed: false);
  } finally {
    if (cd != null) iconvClose(cd);
    allocated.forEach(free);
  }
}
