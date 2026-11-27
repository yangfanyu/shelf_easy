import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart';
import 'package:http_parser/http_parser.dart';
import 'package:mime/mime.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

///
///一些常量
///
///本框架Websocket保留状态码:
///
/// * 4001-4100 服务端保留状态码范围
/// * 4101-4200 客户端保留状态码范围
/// * 4201-4999 可自定义的状态码范围
///
///更多状态码资料参考： https://tools.ietf.org/html/rfc6455#section-7.4.2 和 https://github.com/websockets/ws/issues/715
class EasyConstant {
  /* **************** websocket保留路由 **************** */
  ///初始化路由
  static const routeInitiate = '__initiate__';

  ///心跳包路由
  static const routeHeartick = '__heartick__';

  ///响应包路由
  static const routeResponse = '__response__';

  ///集群点对点消息路由
  static const routeInnerP2P = '__innerP2P__';

  ///集群分组消息路由
  static const routeInnerGRP = '__innerGRP__';

  ///集群广播消息路由
  static const routeInnerALL = '__innerALL__';

  ///集群远程方法路由
  static const routeInnerRMC = '__innerRMC__';

  ///由客户端完成请求的响应
  static const routeFinished = '__finished__';

  /* **************** websocket被关闭的原因 **************** */

  ///服务端解析数据失败
  static const serverCloseByParseError = EasyPacket._(code: 4001, desc: 'serverCloseByParseError');

  ///服务端校验重复id包未通过
  static const serverCloseByRepeatError = EasyPacket._(code: 4002, desc: 'serverCloseByRepeatError');

  ///服务端检验数据签名未通过
  static const serverCloseBySignatureError = EasyPacket._(code: 4003, desc: 'serverCloseBySignatureError');

  ///服务端没有对应的路由方法
  static const serverCloseByRouteNotFound = EasyPacket._(code: 4004, desc: 'serverCloseByRouteNotFound');

  ///服务端没有对应的远程方法
  static const serverCloseByRemoteNotRound = EasyPacket._(code: 4005, desc: 'serverCloseByRemoteNotRound');

  ///服务端会话的套接字发生错误
  static const serverCloseBySocketError = EasyPacket._(code: 4006, desc: 'serverCloseBySocketError');

  ///服务端会话长时间未收到心跳包
  static const serverCloseByTimeoutError = EasyPacket._(code: 4007, desc: 'serverCloseByTimeoutError');

  ///服务端有新会话绑定了同样的uid
  static const serverCloseByNewbindError = EasyPacket._(code: 4008, desc: 'serverCloseByNewbindError');

  ///服务端调用kickout函数关闭会话
  static const serverCloseByKickoutError = EasyPacket._(code: 4009, desc: 'serverCloseByKickoutError');

  ///客户端尝试重新连接
  static const clientCloseByRetry = EasyPacket._(code: 4101, desc: 'clientCloseByRetry');

  ///客户端触发error事件
  static const clientCloseByError = EasyPacket._(code: 4103, desc: 'clientCloseByError');

  ///客户端触发done事件
  static const clientCloseByDone = EasyPacket._(code: 4102, desc: 'clientCloseByDone');

  ///客户端主动关闭连接
  static const clientCloseByDestroy = EasyPacket._(code: 4104, desc: 'clientCloseByDestroy');

  ///客户端未知关闭原因
  static const clientCloseByUnknown = EasyPacket._(code: 4106, desc: 'clientCloseByUnknown');
}

///
///通用异常
///
class EasyException implements Exception {
  ///异常信息
  final String message;

  EasyException(this.message);

  @override
  String toString() => 'EasyException: $message';
}

///
///日志级别
///
///注意保持定义顺序不变，因为[EasyLogger]使用了index值进行判断
///
enum EasyLogLevel {
  //trace
  trace,

  ///debug
  debug,

  ///info
  info,

  ///warn
  warn,

  ///error
  error,

  ///fatal
  fatal,
}

///
///日志方法
///
typedef EasyLogHandler = void Function(EasyLogger instance, String msg, EasyLogLevel logLevel);

///
///日志处理
///
class EasyLogger {
  ///日志处理器
  final EasyLogHandler _logger;

  ///日志级别
  final EasyLogLevel _logLevel;

  ///日志标签
  final String _logTag;

  ///日志输出文件路径
  final String? _logFilePath;

  ///日志文件保存数量
  final int _logFileBackup;

  ///日志文件每份大小（字节）
  final int _logFileMaxBytes;

  String get logTag => _logTag;

  EasyLogger({
    EasyLogHandler? logger,
    EasyLogLevel? logLevel,
    String? logTag,
    String? logFilePath,
    int? logFileBackup,
    int? logFileMaxBytes,
  }) : _logger = logger ?? EasyLogger.printLogger,
       _logLevel = logLevel ?? EasyLogLevel.trace,
       _logTag = logTag ?? 'EasyLogger',
       _logFilePath = logFilePath,
       _logFileBackup = logFileBackup ?? 8,
       _logFileMaxBytes = logFileMaxBytes ?? 8 * 1024 * 1024;

  void logTrace(List<dynamic> args) {
    if (EasyLogLevel.trace.index >= _logLevel.index) {
      _logger(this, '[TRACE] ${DateTime.now().toIso8601String().padRight(26, '0')} $_logTag ${_joinArgs(args)}', EasyLogLevel.trace);
    }
  }

  void logDebug(List<dynamic> args) {
    if (EasyLogLevel.debug.index >= _logLevel.index) {
      _logger(this, '[DEBUG] ${DateTime.now().toIso8601String().padRight(26, '0')} $_logTag ${_joinArgs(args)}', EasyLogLevel.debug);
    }
  }

  void logInfo(List<dynamic> args) {
    if (EasyLogLevel.info.index >= _logLevel.index) {
      _logger(this, '[INFO] ${DateTime.now().toIso8601String().padRight(26, '0')} $_logTag ${_joinArgs(args)}', EasyLogLevel.info);
    }
  }

  void logWarn(List<dynamic> args) {
    if (EasyLogLevel.warn.index >= _logLevel.index) {
      _logger(this, '[WARN] ${DateTime.now().toIso8601String().padRight(26, '0')} $_logTag ${_joinArgs(args)}', EasyLogLevel.warn);
    }
  }

  void logError(List<dynamic> args) {
    if (EasyLogLevel.error.index >= _logLevel.index) {
      _logger(this, '[ERROR] ${DateTime.now().toIso8601String().padRight(26, '0')} $_logTag ${_joinArgs(args)}', EasyLogLevel.error);
    }
  }

  void logFatal(List<dynamic> args) {
    if (EasyLogLevel.fatal.index >= _logLevel.index) {
      _logger(this, '[FATAL] ${DateTime.now().toIso8601String().padRight(26, '0')} $_logTag ${_joinArgs(args)}', EasyLogLevel.fatal);
    }
  }

  ///格式化输出参数数组，参考[List.join]函数
  static String _joinArgs(List<dynamic> args) {
    final iterator = args.iterator;
    if (!iterator.moveNext()) return '';
    final buffer = StringBuffer();
    String element = iterator.current.toString();
    buffer.write(element);
    while (iterator.moveNext()) {
      buffer.write(element.endsWith('\n') ? '' : ' ');
      element = iterator.current.toString();
      buffer.write(element);
    }
    return buffer.toString();
  }

  ///当前输出文件缓存
  static Future _fileLogChain = Future.value();

  ///使用[print]输出到控制台
  static void printLogger(EasyLogger instance, String msg, EasyLogLevel logLevel) {
    switch (logLevel) {
      case EasyLogLevel.trace:
        print('\x1B[34m$msg\x1B[0m');
        break;
      case EasyLogLevel.debug:
        print('\x1B[36m$msg\x1B[0m');
        break;
      case EasyLogLevel.info:
        print('\x1B[32m$msg\x1B[0m');
        break;
      case EasyLogLevel.warn:
        print('\x1B[33m$msg\x1B[0m');
        break;
      case EasyLogLevel.error:
        print('\x1B[31m$msg\x1B[0m');
        break;
      case EasyLogLevel.fatal:
        print('\x1B[35m$msg\x1B[0m');
        break;
    }
  }

  ///使用[stdout]输出到控制台
  static void stdoutLogger(EasyLogger instance, String msg, EasyLogLevel logLevel) {
    switch (logLevel) {
      case EasyLogLevel.trace:
        stdout.writeln('\x1B[34m$msg\x1B[0m');
        break;
      case EasyLogLevel.debug:
        stdout.writeln('\x1B[36m$msg\x1B[0m');
        break;
      case EasyLogLevel.info:
        stdout.writeln('\x1B[32m$msg\x1B[0m');
        break;
      case EasyLogLevel.warn:
        stdout.writeln('\x1B[33m$msg\x1B[0m');
        break;
      case EasyLogLevel.error:
        stdout.writeln('\x1B[31m$msg\x1B[0m');
        break;
      case EasyLogLevel.fatal:
        stdout.writeln('\x1B[35m$msg\x1B[0m');
        break;
    }
  }

  ///采用[Future]链写入日志文件，回调内使用sync I/O：单行写入量极小（微秒级），flush:true 保证崩溃前落盘，使用await反而增加Future分配开销，得不偿失
  static void writeLogger(EasyLogger instance, String msg, EasyLogLevel logLevel) {
    if (instance._logFilePath == null) return;
    _fileLogChain = _fileLogChain.whenComplete(() {
      //检测文件是否存在，不存在则创建新的
      File file = File('${instance._logFilePath}.log');
      if (!file.existsSync()) file.createSync(recursive: true); //同步创建
      //同步写入可避免顺序混乱
      file.writeAsStringSync('$msg\n', mode: FileMode.append, flush: true);
      //检查当前文件大大小，进行备份
      if (file.lengthSync() > instance._logFileMaxBytes) {
        //获取目录下的历史备份文件
        final fileList = <File>[];
        final entityList = file.parent.listSync();
        for (var entity in entityList) {
          if (entity.path.startsWith(file.path)) {
            fileList.add(File(entity.path));
          }
        }
        //根据名称升序排列
        fileList.sort((a, b) => a.path.compareTo(b.path));
        //移除多余的文件
        while (fileList.length > instance._logFileBackup) {
          fileList.removeLast().deleteSync();
        }
        //逆序重命名
        for (var i = fileList.length - 1; i >= 0; i--) {
          fileList[i].renameSync('${instance._logFilePath}.log.${i + 1}');
        }
      }
    });
  }

  ///同时输出到控制台和写入到文件
  static void printAndWriteLogger(EasyLogger instance, String msg, EasyLogLevel logLevel) {
    printLogger(instance, msg, logLevel);
    writeLogger(instance, msg, logLevel);
  }

  ///同时输出到控制台和写入到文件
  static void stdoutAndWriteLogger(EasyLogger instance, String msg, EasyLogLevel logLevel) {
    stdoutLogger(instance, msg, logLevel);
    writeLogger(instance, msg, logLevel);
  }
}

///
///基本配置
///
class EasyConfig {
  ///日志处理方法
  final EasyLogHandler? logger;

  ///日志级别
  final EasyLogLevel? logLevel;

  ///日志标签
  final String? logTag;

  ///日志输出文件路径
  final String? logFilePath;

  ///日志文件保存数量
  final int? logFileBackup;

  ///日志文件每份大小（字节）
  final int? logFileMaxBytes;

  EasyConfig({
    this.logger,
    this.logLevel,
    this.logTag,
    this.logFilePath,
    this.logFileBackup,
    this.logFileMaxBytes,
  });
}

///
///数据包类
///
class EasyPacket<T> {
  ///响应或请求的路由
  final String route;

  ///响应或请求的id
  final int id;

  ///响应或请求的状态码
  final int code;

  ///响应或请求的描述信息
  final String desc;

  ///响应或请求的数据内容
  final Map<String, dynamic>? data;

  ///集群内部包 uid 或 cid 或 广播范围(binded的bool值)
  final String? ucid;

  ///集群内部包随机字符串
  final String? word;

  ///集群内部包签名字符串
  final String? sign;

  ///自定义扩展结果字段，不参与任何转换工作，纯粹由使用者自定义值
  final T? extra;

  ///状态是否正确
  bool get ok => code == 200;

  String get codeDesc => '[$code:$desc]';

  const EasyPacket._({this.route = '', this.id = 0, this.code = 200, this.desc = 'OK', this.data, this.ucid, this.word, this.sign, this.extra});

  /* **************** 服务端推送使用 **************** */

  ///服务端创建推送响应包
  factory EasyPacket.pushresp({required String route, required int id, required int code, required String desc, required Map<String, dynamic>? data}) => EasyPacket._(route: route, id: id, code: code, desc: desc, data: data);

  ///服务端创建推送数据包
  factory EasyPacket.pushdata({required String route, required Map<String, dynamic>? data}) => EasyPacket._(route: route, data: data);

  ///服务端创建推送签名包
  factory EasyPacket.pushsign(String secret, {required String route, required Map<String, dynamic>? data, required String? ucid}) {
    final word = EasySecurity.uuid.v4();
    final sign = EasySecurity.getHmacSha256('$route$word', secret);
    return EasyPacket._(route: route, data: data, ucid: ucid, word: word, sign: sign);
  }

  /* **************** 客户端请求使用 **************** */

  ///客户端创建请求数据包
  factory EasyPacket.request({required String route, required int id, required String desc, required Map<String, dynamic>? data}) => EasyPacket._(route: route, id: id, desc: desc, data: data);

  ///客户端数据发送完毕
  EasyPacket requestFinished() => EasyPacket._(route: EasyConstant.routeFinished, id: id, code: 200, desc: 'Client Side Finished');

  ///客户端收到的状态码错误
  EasyPacket requestStatusCodeError({required int status, String? reason}) => EasyPacket._(route: EasyConstant.routeFinished, id: id, code: status, desc: 'Client Side StatusCode Error: ${reason ?? status}');

  ///客户端未建立连接
  EasyPacket requestNotConnected() => EasyPacket._(route: EasyConstant.routeFinished, id: id, code: 601, desc: 'Client Side Not Connected');

  ///客户端编码数据失败
  EasyPacket requestEncryptError() => EasyPacket._(route: EasyConstant.routeFinished, id: id, code: 602, desc: 'Client Side Encrypt Error');

  ///客户端解码数据失败
  EasyPacket requestDecryptError() => EasyPacket._(route: EasyConstant.routeFinished, id: id, code: 603, desc: 'Client Side Decrypt Error');

  ///客户端未知错误
  EasyPacket requestExceptionError({required Object error}) => EasyPacket._(route: EasyConstant.routeFinished, id: id, code: 604, desc: 'Client side Exception Error: $error');

  ///客户端请求超时
  EasyPacket requestTimeoutError() => EasyPacket._(route: EasyConstant.routeFinished, id: id, code: 605, desc: 'Client Side Timeout Error');

  ///客户端已经销毁
  EasyPacket requestExpiredError() => EasyPacket._(route: EasyConstant.routeFinished, id: id, code: 606, desc: 'Client Side Expired Error');

  /* **************** 服务端响应使用 **************** */

  ///服务端响应
  EasyPacket response({required int code, String? desc, Map<String, dynamic>? data}) => EasyPacket._(route: EasyConstant.routeResponse, id: id, code: code, desc: desc ?? '$code', data: data);

  ///服务端处理成功
  EasyPacket responseOk({String? desc, Map<String, dynamic>? data}) => EasyPacket._(route: EasyConstant.routeResponse, id: id, code: 200, desc: desc ?? 'Server Side OK', data: data);

  ///服务端权限认证未通过
  EasyPacket responseUnauthorized({String? desc}) => EasyPacket._(route: EasyConstant.routeResponse, id: id, code: 401, desc: desc ?? 'Server Side Unauthorized');

  ///服务端禁止客户端访问
  EasyPacket responseMethodNotAllowed({String? desc}) => EasyPacket._(route: EasyConstant.routeResponse, id: id, code: 405, desc: desc ?? 'Server Side Method Not Allowed');

  ///服务端内部错误，无法完成客户端请求
  EasyPacket responseInternalServerError({String? desc}) => EasyPacket._(route: EasyConstant.routeResponse, id: id, code: 500, desc: desc ?? 'Server Side Internal Server Error');

  /* **************** 其他方法 **************** */

  ///根据Map创建新实例
  factory EasyPacket.fromJson(Map<String, dynamic> map) {
    return EasyPacket._(
      route: map['route'],
      id: map['id'],
      code: map['code'],
      desc: map['desc'],
      data: map['data'],
      ucid: map['ucid'],
      word: map['word'],
      sign: map['sign'],
    );
  }

  ///转换为Map格式数据
  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'route': route,
      'id': id,
      'code': code,
      'desc': desc,
    };
    if (data != null) map['data'] = data;
    if (ucid != null) map['ucid'] = ucid;
    if (word != null) map['word'] = word;
    if (sign != null) map['sign'] = sign;
    return map;
  }

  ///克隆一个实例并赋值extra字段
  EasyPacket<E> cloneExtra<E>(E? extra) => EasyPacket<E>._(route: route, id: id, code: code, desc: desc, data: data, ucid: ucid, word: word, sign: sign, extra: extra);

  ///验证签名是否错误
  bool isSignError(String secret) => EasySecurity.getHmacSha256('$route$word', secret) != sign;

  ///jsonEncode(this)抛出的异常被吃掉了，所以需要写成jsonEncode(toJson())
  @override
  String toString() => '$runtimeType(${jsonEncode(toJson())})';
}

///
///加密解密
///
class EasySecurity {
  ///uuid生成器
  static const uuid = Uuid();

  ///计算md5编码
  static String getMd5(String data) {
    return md5.convert(utf8.encode(data)).toString();
  }

  ///计算sha256编码
  static String getSha256(String data) {
    return sha256.convert(utf8.encode(data)).toString();
  }

  ///计算sha512编码
  static String getSha512(String data) {
    return sha512.convert(utf8.encode(data)).toString();
  }

  ///计算hmac-sha256编码
  static String getHmacSha256(String data, String pwd) {
    final hmacSha256 = Hmac(sha256, utf8.encode(pwd)); // HMAC-SHA256
    return hmacSha256.convert(utf8.encode(data)).toString();
  }

  ///计算hmac-sha512编码
  static String getHmacSha512(String data, String pwd) {
    final hmacSha512 = Hmac(sha512, utf8.encode(pwd)); // HMAC-SHA512
    return hmacSha512.convert(utf8.encode(data)).toString();
  }

  ///将数据包进行加密，采用随机生成iv和key的AES加密算法（CBC、Pkcs7）
  ///
  /// * [data] 要加密的数据包
  /// * [pwd] 加密的密码
  /// * [binary] 返回结果是否为二进制数组
  ///
  ///[binary]为true时返回[Uint8List]，为false时返回[String]类型
  static dynamic encrypt(EasyPacket data, String? pwd, bool binary) {
    try {
      String plainText = jsonEncode(data);
      if (pwd != null) {
        final hmacSha256 = Hmac(sha256, utf8.encode(pwd)); // HMAC-SHA256
        final salt = Key.fromSecureRandom(16).bytes;
        final iv = Key.fromSecureRandom(16).bytes;
        final key = Uint8List.fromList(hmacSha256.convert(salt).bytes);
        final aesCrypto = Encrypter(AES(Key(key), mode: AESMode.cbc, padding: 'PKCS7'));
        final body = aesCrypto.encrypt(plainText, iv: IV(iv)).bytes;
        final encRes = Uint8List(salt.length + iv.length + body.length);
        _copyUint8List(encRes, salt, 0);
        _copyUint8List(encRes, iv, salt.length);
        _copyUint8List(encRes, body, salt.length + iv.length);
        return binary ? encRes : base64Encode(encRes);
      } else {
        return binary ? plainText.codeUnits : plainText;
      }
    } catch (error) {
      return null;
    }
  }

  ///将收到的数据进行解密，采用随机生成iv和key的AES解密算法（CBC、Pkcs7）
  ///
  /// * [data] 要解密的数据
  /// * [pwd] 解密的密码
  ///
  static EasyPacket? decrypt(dynamic data, String? pwd) {
    try {
      if (pwd != null) {
        final hmacSha256 = Hmac(sha256, utf8.encode(pwd)); // HMAC-SHA256
        Uint8List bytes;
        if (data is String) {
          bytes = base64Decode(data);
        } else if (data is ByteBuffer) {
          bytes = data.asUint8List(); //Web is NativeByteBuffer
        } else if (data is Uint8List) {
          bytes = data; //Native is Uint8List
        } else {
          return null;
        }
        final salt = bytes.sublist(0, 16);
        final iv = bytes.sublist(16, 32);
        final key = Uint8List.fromList(hmacSha256.convert(salt).bytes);
        final body = bytes.sublist(32);
        final aesCrypto = Encrypter(AES(Key(key), mode: AESMode.cbc, padding: 'PKCS7'));
        final decRes = aesCrypto.decrypt(Encrypted(body), iv: IV(iv));
        return EasyPacket.fromJson(jsonDecode(decRes));
      } else {
        return EasyPacket.fromJson(jsonDecode(data is String ? data : String.fromCharCodes(data)));
      }
    } catch (error) {
      return null;
    }
  }

  ///拷贝字节数组
  ///
  /// * [to] 保存的子节数组
  /// * [from] 来源的子节数组
  /// * [toOffset] 在[to]数组中的从这个位置开始保存
  ///
  static void _copyUint8List(Uint8List to, Uint8List from, int toOffset) {
    for (int i = 0; i < from.length; i++) {
      to[toOffset + i] = from[i];
    }
  }
}

///媒体扩展
enum EasyMediaExtension {
  png('png'),
  jpeg('jpeg'),
  jpg('jpg'),
  gif('gif'),
  webp('webp'),
  bmp('bmp'),
  ico('ico'),
  tiff('tiff'),
  heic('heic'),
  heif('heif'),
  avif('avif'),
  svg('svg'),
  mp3('mp3'),
  wav('wav'),
  ogg('ogg'),
  flac('flac'),
  aac('aac'),
  m4a('m4a'),
  aiff('aiff'),
  weba('weba'),
  mp4('mp4'),
  mov('mov'),
  avi('avi'),
  flv('flv'),
  mkv('mkv'),
  webm('webm'),
  threeGp('3gp'),
  m4v('m4v'),
  pdf('pdf'),
  doc('doc'),
  xls('xls'),
  ppt('ppt'),
  docx('docx'),
  xlsx('xlsx'),
  pptx('pptx'),
  zip('zip'),
  rtf('rtf'),
  xml('xml'),
  html('html'),
  csv('csv'),
  txt('txt'),
  json('json'),
  bin('bin');

  const EasyMediaExtension(this.extensionName);

  ///扩展名称(不含点号，全小写)
  final String extensionName;
}

///媒体类型
class EasyMediaType {
  final MediaType mediaType;

  EasyMediaType(this.mediaType);

  ///根据文件内容字节数组创建
  ///
  ///按文件头魔数判断类型，支持常用图片、音频、视频、html、pdf、office文档等，
  ///无法识别时回退`application/octet-stream`；识别只需读取文件头（8KB以内），开销极小
  factory EasyMediaType.fromBytes(Uint8List bytes) {
    try {
      return EasyMediaType(MediaType.parse(_lookupFromBytes(bytes)));
    } catch (error) {
      return EasyMediaType(MediaType.parse('application/octet-stream'));
    }
  }

  ///根据xxx/yyy字符串创建
  ///
  ///null、空串或非法字符串(如'abc')均不抛异常，回退二进制流类型
  factory EasyMediaType.fromMimeType(String? mimeType) {
    try {
      return EasyMediaType(MediaType.parse(mimeType == null || mimeType.isEmpty ? 'application/octet-stream' : mimeType));
    } catch (error) {
      return EasyMediaType(MediaType.parse('application/octet-stream'));
    }
  }

  ///获取媒体扩展，无法识别时返回[EasyMediaExtension.bin]；
  ///
  ///扩展名全小写，字符串通过[EasyMediaExtension.extensionName]获取
  EasyMediaExtension get mediaExtension {
    switch (mediaType.mimeType) {
      case 'image/png':
        return EasyMediaExtension.png;
      case 'image/jpeg':
        return EasyMediaExtension.jpeg;
      case 'image/jpg':
        return EasyMediaExtension.jpg;
      case 'image/gif':
        return EasyMediaExtension.gif;
      case 'image/webp':
        return EasyMediaExtension.webp;
      case 'image/bmp':
        return EasyMediaExtension.bmp;
      case 'image/x-icon':
        return EasyMediaExtension.ico;
      case 'image/tiff':
        return EasyMediaExtension.tiff;
      case 'image/heic':
        return EasyMediaExtension.heic;
      case 'image/heif':
        return EasyMediaExtension.heif;
      case 'image/avif':
        return EasyMediaExtension.avif;
      case 'image/svg+xml':
        return EasyMediaExtension.svg;
      case 'audio/mpeg':
        return EasyMediaExtension.mp3;
      case 'audio/x-wav':
        return EasyMediaExtension.wav;
      case 'audio/wav': //标准别名
        return EasyMediaExtension.wav;
      case 'audio/ogg':
        return EasyMediaExtension.ogg;
      case 'audio/x-flac':
        return EasyMediaExtension.flac;
      case 'audio/aac':
        return EasyMediaExtension.aac;
      case 'audio/mp4':
        return EasyMediaExtension.m4a;
      case 'audio/x-aiff':
        return EasyMediaExtension.aiff;
      case 'audio/weba':
        return EasyMediaExtension.weba;
      case 'video/mp4':
        return EasyMediaExtension.mp4;
      case 'video/quicktime':
        return EasyMediaExtension.mov;
      case 'video/x-msvideo':
        return EasyMediaExtension.avi;
      case 'video/x-flv':
        return EasyMediaExtension.flv;
      case 'video/x-matroska':
        return EasyMediaExtension.mkv;
      case 'video/webm':
        return EasyMediaExtension.webm;
      case 'video/3gpp':
        return EasyMediaExtension.threeGp;
      case 'video/x-m4v':
        return EasyMediaExtension.m4v;
      case 'application/pdf':
        return EasyMediaExtension.pdf;
      case 'application/msword':
        return EasyMediaExtension.doc;
      case 'application/vnd.ms-excel':
        return EasyMediaExtension.xls;
      case 'application/vnd.ms-powerpoint':
        return EasyMediaExtension.ppt;
      case 'application/vnd.openxmlformats-officedocument.wordprocessingml.document':
        return EasyMediaExtension.docx;
      case 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet':
        return EasyMediaExtension.xlsx;
      case 'application/vnd.openxmlformats-officedocument.presentationml.presentation':
        return EasyMediaExtension.pptx;
      case 'application/zip':
        return EasyMediaExtension.zip;
      case 'application/rtf':
        return EasyMediaExtension.rtf;
      case 'application/xml':
        return EasyMediaExtension.xml;
      case 'text/xml': //标准别名
        return EasyMediaExtension.xml;
      case 'text/html':
        return EasyMediaExtension.html;
      case 'text/csv':
        return EasyMediaExtension.csv;
      case 'text/plain':
        return EasyMediaExtension.txt;
      case 'application/json':
        return EasyMediaExtension.json;
      case 'application/octet-stream':
        return EasyMediaExtension.bin;
      default:
        return EasyMediaExtension.bin;
    }
  }

  ///zip本地文件头标记
  static const _pkZip = [0x50, 0x4B, 0x03, 0x04];

  ///OLE复合文档头标记(doc/xls/ppt)
  static const _ole = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];

  ///RIFF容器头标记
  static const _riff = [0x52, 0x49, 0x46, 0x46];

  ///从字节内容推断mimeType
  static String _lookupFromBytes(Uint8List bytes) {
    const unknown = 'application/octet-stream';
    if (bytes.isEmpty) return unknown;
    //1、mime包魔数识别（只读取文件头，性能开销极小）
    final mimeType = lookupMimeType('', headerBytes: bytes);
    if (mimeType != null && mimeType != 'audio/weba') return mimeType;
    //2、matroska容器(1A45DFA3)与weba魔数相同，按DocType修正mkv/webm误判
    if (mimeType == 'audio/weba') {
      final docType = _ascii(bytes, 0, 44).replaceAll('\x00', '');
      if (docType.contains('webm')) return 'video/webm';
      if (docType.contains('matroska')) return 'video/x-matroska';
      return mimeType!;
    }
    //3、补充mime包未覆盖的魔数(bmp/ico/flv/ogg/avi/mov/m4a/avif/mp3裸流等)
    final extra = _matchExtraMagic(bytes);
    if (extra != null) return extra;
    //4、zip容器：按条目名区分docx/xlsx/pptx与普通zip
    if (_matchAt(bytes, 0, _pkZip)) return _fromZip(bytes);
    //5、OLE复合文档：按内部流名区分doc/xls/ppt，无法区分时直接按二进制处理
    if (_matchAt(bytes, 0, _ole)) return _fromOle(bytes) ?? unknown;
    //6、文本类内容：svg/html/rtf/xml/csv/纯文本
    return _fromText(bytes) ?? unknown;
  }

  ///补充魔数匹配
  static String? _matchExtraMagic(Uint8List bytes) {
    //RIFF容器：WAVE/WEBP已由mime包处理，这里补充AVI
    if (_matchAt(bytes, 0, _riff)) {
      if (_matchAt(bytes, 8, [0x41, 0x56, 0x49, 0x20])) return 'video/x-msvideo'; //RIFF....AVI
      return null;
    }
    //ISO-BMFF容器：按ftyp品牌识别(mime包未覆盖的品牌)；优先级高于ico，避免与首box长度256的mp4冲突
    if (_matchAt(bytes, 4, [0x66, 0x74, 0x79, 0x70])) {
      switch (_ascii(bytes, 8, 12)) {
        case 'qt  ':
          return 'video/quicktime'; //mov
        case 'M4A ':
          return 'audio/mp4'; //m4a
        case 'avif':
        case 'avis':
          return 'image/avif';
        case 'm4v ':
          return 'video/x-m4v';
        case 'hevc':
        case 'heim':
        case 'hevs':
          return 'image/heic';
      }
      return null;
    }
    if (_matchAt(bytes, 0, [0x4F, 0x67, 0x67, 0x53])) return 'audio/ogg'; //OggS(mime包的ogg魔数有误，此处补充)
    if (_matchAt(bytes, 0, [0x46, 0x4C, 0x56, 0x01])) return 'video/x-flv'; //FLV+版本号(要求第4字节为0x01，避免误判纯文本)
    if (_matchAt(bytes, 0, [0xFF, 0xF2]) || _matchAt(bytes, 0, [0xFF, 0xF3])) return 'audio/mpeg'; //mpeg-2/2.5层3裸流
    //bmp：'BM'过于宽松，需校验偏移14处的DIB头长度(常见12/40/52/56/64/108/124)，避免误判以BM开头的纯文本
    if (_matchAt(bytes, 0, [0x42, 0x4D])) {
      const dibSizes = [12, 40, 52, 56, 64, 108, 124];
      if (dibSizes.contains(_readUint32LE(bytes, 14))) return 'image/bmp';
      return null;
    }
    //ico：放最后，避免与首box长度恰好为256字节的mp4冲突
    if (_matchAt(bytes, 0, [0x00, 0x00, 0x01, 0x00])) return 'image/x-icon';
    return null;
  }

  ///zip容器内容识别
  static String _fromZip(Uint8List bytes) {
    //zip条目名以明文存储在本地文件头中，扫描前4KB即可覆盖文件头部条目
    final head = _ascii(bytes, 0, 4096);
    if (head.contains('[Content_Types].xml')) {
      if (head.contains('word/')) return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      //ppt先于xl检查：带内嵌Excel图表的pptx同时含有ppt/与xl/条目
      if (head.contains('ppt/')) return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      if (head.contains('xl/')) return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    }
    return 'application/zip';
  }

  ///OLE复合文档内容识别
  static String? _fromOle(Uint8List bytes) {
    //目录项名称以UTF-16LE明文存储，扫描前8KB并剔除UTF-16的零字节后匹配流名
    final head = _ascii(bytes, 0, 8192).replaceAll('\x00', '').toLowerCase();
    if (head.contains('worddocument')) return 'application/msword';
    if (head.contains('powerpoint')) return 'application/vnd.ms-powerpoint';
    if (head.contains('workbook') || head.contains('book')) return 'application/vnd.ms-excel'; //Workbook/Book
    return null;
  }

  ///文本类内容识别
  static String? _fromText(Uint8List bytes) {
    final end = bytes.length < 4096 ? bytes.length : 4096;
    final sample = bytes.sublist(0, end);
    //包含NUL字节视为二进制内容；UTF-8/GBK文本首字节不可能是0xFF(常见于jpg/mp3等截断头)
    if (sample.contains(0) || sample[0] == 0xFF) return null;
    var text = String.fromCharCodes(sample);
    if (end >= 3 && sample[0] == 0xEF && sample[1] == 0xBB && sample[2] == 0xBF) text = text.substring(3); //剔除UTF-8 BOM
    text = text.trim().toLowerCase();
    //svg：直接以<svg开头，或<?xml声明中包含<svg
    if (text.startsWith('<svg') || (text.startsWith('<?xml') && text.contains('<svg'))) return 'image/svg+xml';
    if (text.startsWith('<!doctype html') || text.startsWith('<html')) return 'text/html';
    if (text.startsWith(r'{\rtf')) return 'application/rtf';
    if (text.startsWith('<?xml')) {
      if (text.contains('<html')) return 'text/html'; //xhtml
      return 'application/xml';
    }
    //csv启发式：首行至少2个逗号且第二行含逗号
    final lines = text.split('\n');
    if (lines.length >= 2 && ','.allMatches(lines[0]).length >= 2 && lines[1].contains(',')) return 'text/csv';
    return 'text/plain';
  }

  ///小端序读取uint32（越界返回0）
  static int _readUint32LE(Uint8List bytes, int offset) {
    if (offset + 4 > bytes.length) return 0;
    return bytes[offset] | (bytes[offset + 1] << 8) | (bytes[offset + 2] << 16) | (bytes[offset + 3] << 24);
  }

  ///读取字节区间为latin-1字符串（越界自动截断）
  static String _ascii(Uint8List bytes, int start, int end) {
    if (start < 0) start = 0;
    if (end > bytes.length) end = bytes.length;
    if (start >= end) return '';
    return String.fromCharCodes(bytes.sublist(start, end));
  }

  ///检查[offset]处的字节是否与[pattern]一致
  static bool _matchAt(Uint8List bytes, int offset, List<int> pattern) {
    if (offset + pattern.length > bytes.length) return false;
    for (var i = 0; i < pattern.length; i++) {
      if (bytes[offset + i] != pattern[i]) return false;
    }
    return true;
  }
}

///
///客户端配置
///
class EasyClientConfig extends EasyConfig {
  ///http、websocket服务器域名
  final String host;

  ///http、websocket服务器端口号
  final int port;

  ///http、websocket数据加解密密码
  final String? pwd;

  ///http、websocket是否用二进制传输
  final bool binary;

  ///websocket请求超时时间（毫秒）
  final int timeout;

  ///websocket发送心跳包的间隔（秒），建议与服务端[EasyServerConfig.heart]保持一致
  final int heartick;

  ///websocket断线重连的间隔（秒）
  final int conntick;

  ///http、websocket是否启用ssl证书模式
  final bool sslEnable;

  ///http请求地址
  String get httpUrl => sslEnable ? 'https://$host:$port' : 'http://$host:$port';

  ///websocket连接地址
  String get websocketUrl => sslEnable ? 'wss://$host:$port' : 'ws://$host:$port';

  EasyClientConfig({
    super.logger,
    super.logLevel,
    super.logTag,
    super.logFilePath,
    super.logFileBackup,
    super.logFileMaxBytes,
    required this.host,
    required this.port,
    this.pwd,
    this.binary = false,
    this.timeout = 30 * 1000,
    this.heartick = 60,
    this.conntick = 6,
    this.sslEnable = false,
  });

  factory EasyClientConfig.fromSourceAndArgs({
    required EasyClientConfig source,
    EasyLogHandler? logger,
    EasyLogLevel? logLevel,
    String? logTag,
    String? logFilePath,
    int? logFileBackup,
    int? logFileMaxBytes,
    String? host,
    int? port,
    String? pwd,
    bool? binary,
    int? timeout,
    int? heartick,
    int? conntick,
    bool? sslEnable,
  }) {
    return EasyClientConfig(
      logger: logger ?? source.logger,
      logLevel: logLevel ?? source.logLevel,
      logTag: logTag ?? source.logTag,
      logFilePath: logFilePath ?? source.logFilePath,
      logFileBackup: logFileBackup ?? source.logFileBackup,
      logFileMaxBytes: logFileMaxBytes ?? source.logFileMaxBytes,
      host: host ?? source.host,
      port: port ?? source.port,
      pwd: pwd ?? source.pwd,
      binary: binary ?? source.binary,
      timeout: timeout ?? source.timeout,
      heartick: heartick ?? source.heartick,
      conntick: conntick ?? source.conntick,
      sslEnable: sslEnable ?? source.sslEnable,
    );
  }
}

///
///客户端事件监听器
///
class EasyClientListener {
  ///消息处理函数
  final void Function(EasyPacket packet)? ondata;

  ///是否触发一次后就移除
  final bool once;

  EasyClientListener({this.ondata, this.once = false});
}

///
///客户端请求处理器
///
class EasyClientRequester {
  //请求数据包
  final EasyPacket packet;

  ///异步完成器
  final Completer<EasyPacket> completer;

  ///请求的时间（毫秒时间戳）
  final int time;

  EasyClientRequester(this.packet, this.completer) : time = DateTime.now().millisecondsSinceEpoch;
}

///
///服务端配置
///
class EasyServerConfig extends EasyConfig {
  ///监听域名
  final String host;

  ///监听端口号
  final int port;

  ///数据加解密密码，为null时不启用数据加解密
  final String? pwd;

  ///内部通讯数据包签名验签密钥
  final String secret;

  ///为true时使用二进制收发数据，为false时使用字符串收发数据
  final bool binary;

  ///心跳检测周期（毫秒）
  final int heart;

  ///两个心跳包之间的最大间隔时间（毫秒）
  final int timeout;

  ///校验重复包的包id缓存数量
  final int reqIdCache;

  ///从请求获取ip地址的请求头
  final String reqIpHeader;

  ///响应数据的gzip压缩级别，
  final int gzipLevel;

  ///响应数据的gzip压缩最小字节
  final int gzipMinBytes;

  ///响应数据的gzip压缩需忽略类型
  final List<String> gzipNotContentTypes;

  ///响应数据的X-Powered-By信息
  final String xPoweredByHeader;

  ///响应数据的额外header信息
  final Map<String, String>? httpHeaders;

  ///ssl模式key文件路径
  final String? sslKeyFile;

  ///ssl模式key文件密码
  final String? sslKeyPasswd;

  ///ssl模式cer文件路径
  final String? sslCerFile;

  ///ssl模式cer文件密码
  final String? sslCerPasswd;

  ///与TCP并发连接有关，参考文献：https://blog.csdn.net/daocaokafei/article/details/115336575
  final int? backlog;

  ///需要远程连接的集群分组
  final List<String>? links;

  ///数据库配置信息
  final EasyUniDbConfig? uniDbConfig;

  ///集群节点启动隔离线程的数量，建议只对web服务设置设置该值>1，因为websocket服务每个session是有状态的
  final int isolateInstances;

  ///集群节点需要远程连接的集群分组配置信息，启动后自动通过[initClusterLinksConfigs]方法进行初始化
  final Map<String, List<EasyServerConfig>> clusterLinksConfigs;

  ///为true时启用ssl证书模式，对空字符串进行判断来支持这种情况：默认配置启用证书，而指定配置无证书
  bool get sslEnable => sslKeyFile != null && sslKeyFile != '' && sslCerFile != null && sslCerFile != '';

  ///http请求地址
  String get httpUrl => sslEnable ? 'https://$host:$port' : 'http://$host:$port';

  ///websocket连接地址
  String get websocketUrl => sslEnable ? 'wss://$host:$port' : 'ws://$host:$port';

  EasyServerConfig({
    super.logger,
    super.logLevel,
    super.logTag,
    super.logFilePath,
    super.logFileBackup,
    super.logFileMaxBytes,
    required this.host,
    required this.port,
    this.pwd,
    this.secret = 'secret',
    this.binary = false,
    this.heart = 60 * 1000,
    this.timeout = 60 * 1000 * 3,
    this.reqIdCache = 32,
    this.reqIpHeader = 'x-forwarded-for',
    this.gzipLevel = 4,
    this.gzipMinBytes = 512,
    this.gzipNotContentTypes = const [],
    this.xPoweredByHeader = 'shelf_easy',
    this.httpHeaders,
    this.sslKeyFile,
    this.sslKeyPasswd,
    this.sslCerFile,
    this.sslCerPasswd,
    this.backlog,
    this.links,
    this.uniDbConfig,
    this.isolateInstances = 1,
  }) : clusterLinksConfigs = {};

  factory EasyServerConfig.fromClusterNodeConfig({
    required EasyClusterNodeConfig serverConfig,
    required EasyClusterNodeConfig? globalConfig,
    required String defaultLogTag,
    required String defaultLogFilePath,
  }) {
    final databaseConfig = serverConfig.uniDbConfig ?? globalConfig?.uniDbConfig;
    return EasyServerConfig(
      logger: serverConfig.logger ?? globalConfig?.logger,
      logLevel: serverConfig.logLevel ?? globalConfig?.logLevel,
      logTag: serverConfig.logTag ?? globalConfig?.logTag ?? defaultLogTag,
      logFilePath: serverConfig.logFilePath ?? globalConfig?.logFilePath ?? defaultLogFilePath,
      logFileBackup: serverConfig.logFileBackup ?? globalConfig?.logFileBackup,
      logFileMaxBytes: serverConfig.logFileMaxBytes ?? globalConfig?.logFileMaxBytes,
      host: serverConfig.host ?? globalConfig?.host ?? 'anyIPv4',
      port: serverConfig.port ?? globalConfig?.port ?? 8080,
      pwd: serverConfig.pwd ?? globalConfig?.pwd,
      secret: serverConfig.secret ?? globalConfig?.secret ?? 'secret',
      binary: serverConfig.binary ?? globalConfig?.binary ?? false,
      heart: serverConfig.heart ?? globalConfig?.heart ?? 60 * 1000,
      timeout: serverConfig.timeout ?? globalConfig?.timeout ?? 60 * 1000 * 3,
      reqIdCache: serverConfig.reqIdCache ?? globalConfig?.reqIdCache ?? 32,
      reqIpHeader: serverConfig.reqIpHeader ?? globalConfig?.reqIpHeader ?? 'x-forwarded-for',
      gzipLevel: serverConfig.gzipLevel ?? globalConfig?.gzipLevel ?? 4,
      gzipMinBytes: serverConfig.gzipMinBytes ?? globalConfig?.gzipMinBytes ?? 512,
      gzipNotContentTypes: serverConfig.gzipNotContentTypes ?? globalConfig?.gzipNotContentTypes ?? const [],
      xPoweredByHeader: serverConfig.xPoweredByHeader ?? globalConfig?.xPoweredByHeader ?? 'shelf_easy',
      httpHeaders: serverConfig.httpHeaders ?? globalConfig?.httpHeaders,
      sslKeyFile: serverConfig.sslKeyFile ?? globalConfig?.sslKeyFile,
      sslKeyPasswd: serverConfig.sslKeyPasswd ?? globalConfig?.sslKeyPasswd,
      sslCerFile: serverConfig.sslCerFile ?? globalConfig?.sslCerFile,
      sslCerPasswd: serverConfig.sslCerPasswd ?? globalConfig?.sslCerPasswd,
      backlog: serverConfig.backlog ?? globalConfig?.backlog,
      links: serverConfig.links ?? globalConfig?.links,
      uniDbConfig: databaseConfig == null
          ? null
          : EasyUniDbConfig(
              logger: databaseConfig.logger ?? serverConfig.logger ?? globalConfig?.logger,
              logLevel: databaseConfig.logLevel ?? serverConfig.logLevel ?? globalConfig?.logLevel,
              logTag: databaseConfig.logTag ?? serverConfig.logTag ?? globalConfig?.logTag ?? '$defaultLogTag [${databaseConfig.driver.name}://${databaseConfig.host}:${databaseConfig.port}]',
              logFilePath: databaseConfig.logFilePath ?? serverConfig.logFilePath ?? globalConfig?.logFilePath ?? defaultLogFilePath,
              logFileBackup: databaseConfig.logFileBackup ?? serverConfig.logFileBackup ?? globalConfig?.logFileBackup,
              logFileMaxBytes: databaseConfig.logFileMaxBytes ?? serverConfig.logFileMaxBytes ?? globalConfig?.logFileMaxBytes,
              driver: databaseConfig.driver,
              host: databaseConfig.host,
              port: databaseConfig.port,
              user: databaseConfig.user,
              password: databaseConfig.password,
              db: databaseConfig.db,
              poolSize: databaseConfig.poolSize,
              poolLazy: databaseConfig.poolLazy,
              idleTimeMs: databaseConfig.idleTimeMs,
              params: databaseConfig.params,
            ),
      isolateInstances: serverConfig.isolateInstances ?? globalConfig?.isolateInstances ?? 1,
    );
  }

  ///初始化需要远程连接的集群分组配置信息
  void initClusterLinksConfigs(Map<String, List<EasyServerConfig>> clusterServerConfigs) {
    links?.forEach((cluster) {
      clusterLinksConfigs[cluster] = clusterServerConfigs[cluster] ?? [];
    });
  }
}

///
///服务端会话
///
class EasyServerSession {
  ///id自增量
  static int _increment = 1;

  ///会话id
  final int _id;

  ///套接字
  final WebSocketChannel _socket;

  ///ip地址
  final String _ip;

  ///自定义缓存数据
  final Map<String, dynamic> _context;

  ///自定义消息推送组
  final Map<String, bool> _channel;

  ///最近请求的id列表
  final List<int> _reqIds;

  ///最近收到心跳包的时间
  int _lastHeart;

  ///用户id
  String? _uid;

  ///用户token
  String? _token;

  ///创建实例
  ///
  ///[socket] 客户端的websocket连接
  ///
  ///[ip] 客户端ip地址
  EasyServerSession({
    required WebSocketChannel socket,
    required String ip,
  }) : _id = _increment++,
       _socket = socket,
       _ip = ip,
       _context = {},
       _channel = {},
       _reqIds = [],
       _uid = null,
       _lastHeart = DateTime.now().millisecondsSinceEpoch;

  ///发送数据
  void send(dynamic data) {
    _socket.sink.add(data);
  }

  ///关闭连接
  void close(int code, String resaon) => _socket.sink.close(code, resaon);

  ///缓存键值对数据
  void setContext<T>(String key, T value) => _context[key] = value;

  ///读取键值对数据
  T getContext<T>(String key) => _context[key];

  ///删除键值对数据
  void delContext(String key) => _context.remove(key);

  ///加入指定推送组
  void joinChannel(String cid) => _channel[cid] = true;

  ///退出指定推送组
  void quitChannel(String cid) => _channel.remove(cid);

  ///遍历已加入的全部推送组
  void eachChannel(void Function(String cid) callback) {
    final keys = _channel.keys.toList(); //callback可能有remove操作，因此将key读取出来转换为List后更安全
    for (var key in keys) {
      callback(key);
    }
  }

  ///更新流量统计信息，同时返回是否收到重复包
  ///
  ///[reqId] 请求id
  ///
  ///[cacheSize] 缓存reqId数量上限
  bool isRepeat(int reqId, int cacheSize) {
    if (_reqIds.lastIndexOf(reqId) >= 0) {
      return true; //收到重复包
    }
    if (_reqIds.length >= cacheSize) {
      _reqIds.removeRange(0, cacheSize ~/ 2); //清掉队列前的一半缓存
    }
    _reqIds.add(reqId);
    return false;
  }

  ///更新最近收到心跳包的时间
  void heartick() => _lastHeart = DateTime.now().millisecondsSinceEpoch;

  ///是否已经超时未收到心跳包
  ///
  ///[timeout] 超时时间（毫秒）
  bool isExpired(int timeout) => DateTime.now().millisecondsSinceEpoch > _lastHeart + timeout;

  ///绑定用户信息
  void bindUser(String uid, {required String? token}) {
    _uid = uid;
    _token = token;
  }

  ///解绑用户信息
  void unbindUser() {
    _uid = null;
    _token = null;
  }

  ///是否绑定了uid
  bool isBinded() => _uid != null;

  ///自增id
  int get id => _id;

  ///ip地址
  String get ip => _ip;

  ///用户id
  String? get uid => _uid;

  ///用户token
  String? get token => _token;

  ///信息
  String get info => '[$_ip $_id ${_uid ?? 'uid'}]';

  ///连接关闭的状态码
  int? get closeCode => _socket.closeCode;

  ///连接关闭的状态信息
  String? get closeReason => _socket.closeReason;
}

///
///数据库类型
///
enum EasyUniDbDriver {
  ///原生dart实现
  mongo,

  ///桥接rust实现
  bridge,
}

///
///数据库配置
///
class EasyUniDbConfig extends EasyConfig {
  ///驱动类型
  final EasyUniDbDriver driver;

  ///数据库域名
  final String host;

  ///数据库端口
  final int port;

  ///数据库用户名
  final String? user;

  ///数据库密码
  final String? password;

  ///数据库名称
  final String db;

  ///连接池大小
  final int poolSize;

  ///连接池懒加载
  final bool poolLazy;

  ///连接空闲毫秒
  final int idleTimeMs;

  ///其他连接参数
  final Map<String, String> params;

  EasyUniDbConfig({
    super.logger,
    super.logLevel,
    super.logTag,
    super.logFilePath,
    super.logFileBackup,
    super.logFileMaxBytes,
    required this.driver,
    required this.host,
    required this.port,
    this.user,
    this.password,
    required this.db,
    this.poolSize = 8,
    this.poolLazy = true,
    this.idleTimeMs = 30 * 60 * 1000, //30分钟
    required this.params,
  });
}

///
///集群节点配置
///
class EasyClusterNodeConfig extends EasyConfig {
  ///监听域名
  final String? host;

  ///监听端口号
  final int? port;

  ///数据加解密密码，为null时不启用数据加解密
  final String? pwd;

  ///内部通讯数据包签名验签密钥
  final String? secret;

  ///为true时使用二进制收发数据，为false时使用字符串收发数据
  final bool? binary;

  ///心跳检测周期（毫秒）
  final int? heart;

  ///两个心跳包之间的最大间隔时间（毫秒）
  final int? timeout;

  ///校验重复包的包id缓存数量
  final int? reqIdCache;

  ///从请求获取ip地址的请求头
  final String? reqIpHeader;

  ///响应数据的gzip压缩级别，
  final int? gzipLevel;

  ///响应数据的gzip压缩最小字节
  final int? gzipMinBytes;

  ///响应数据的gzip压缩需忽略类型
  final List<String>? gzipNotContentTypes;

  ///响应数据的X-Powered-By信息
  final String? xPoweredByHeader;

  ///响应数据的额外header信息
  final Map<String, String>? httpHeaders;

  ///ssl模式key文件路径
  final String? sslKeyFile;

  ///ssl模式key文件密码
  final String? sslKeyPasswd;

  ///ssl模式cer文件路径
  final String? sslCerFile;

  ///ssl模式cer文件密码
  final String? sslCerPasswd;

  ///与TCP并发连接有关，参考文献：https://blog.csdn.net/daocaokafei/article/details/115336575
  final int? backlog;

  ///需要远程连接的集群分组
  final List<String>? links;

  ///数据库配置信息
  final EasyUniDbConfig? uniDbConfig;

  ///集群节点启动隔离线程的数量，建议只对web服务设置设置该值>1，因为websocket服务每个session是有状态的
  final int? isolateInstances;

  ///默认值见[EasyServerConfig.fromClusterNodeConfig]方法的实现
  EasyClusterNodeConfig({
    super.logger,
    super.logLevel,
    super.logTag,
    super.logFilePath,
    super.logFileBackup,
    super.logFileMaxBytes,
    this.host,
    this.port,
    this.pwd,
    this.secret,
    this.binary,
    this.heart,
    this.timeout,
    this.reqIdCache,
    this.reqIpHeader,
    this.gzipLevel,
    this.gzipMinBytes,
    this.gzipNotContentTypes,
    this.xPoweredByHeader,
    this.httpHeaders,
    this.sslKeyFile,
    this.sslKeyPasswd,
    this.sslCerFile,
    this.sslCerPasswd,
    this.backlog,
    this.links,
    this.uniDbConfig,
    this.isolateInstances,
  });
}

///
///代码生成器配置
///
class EasyCoderConfig extends EasyConfig {
  static const defaultType = '__defaultType__';

  ///导出文件路径
  final String absFolder;

  ///模型继承类型
  final String baseClass;

  ///代码缩进单位
  final String indent;

  //模型_id自动生成有效值
  final bool autoId;

  ///成员数据类型toJson方法
  final Map<String, String> fieldsToJsonVals;

  ///基本数据类型fromJson方法-值转换（用来解析 非List 与 非Map 类型）
  final Map<String, String> baseFromJsonVals;

  ///嵌套数据类型fromJson方法-键转换（用来解析 `Map<KeyType, ValType>` 的 `KeyType`。jsonEncode操作Map时只支持以字符串为key，mongo数据库保存Map时只支持以字符串为key）
  final Map<String, String> nestFromJsonKeys;

  ///嵌套数据类型fromJson方法-值转换（用来解析 `List<ValType>` 与 `Map<KeyType, ValType>` 的 `ValType`）
  final Map<String, String> nestFromJsonVals;

  EasyCoderConfig({
    super.logger,
    super.logLevel,
    super.logTag,
    super.logFilePath,
    super.logFileBackup,
    super.logFileMaxBytes,
    required this.absFolder,
    this.baseClass = 'DbBaseModel',
    this.indent = '  ',
    this.autoId = true,
    Map<String, String> customFieldsToJsonVals = const {},
    Map<String, String> customBaseFromJsonVals = const {},
    Map<String, String> customNestFromJsonKeys = const {},
    Map<String, String> customNestFromJsonVals = const {},
  }) : fieldsToJsonVals = {
         defaultType: 'DbQueryField.toBaseType(#)',
         ...customFieldsToJsonVals,
       },
       baseFromJsonVals = {
         'int': 'DbQueryField.tryParseInt(#)',
         'double': 'DbQueryField.tryParseDouble(#)',
         'num': 'DbQueryField.tryParseNum(#)',
         'bool': 'DbQueryField.tryParseBool(#)',
         'String': 'DbQueryField.tryParseString(#)',
         'ObjectId': 'DbQueryField.tryParseObjectId(#)',
         defaultType: '# is Map ? @.fromJson(#) : #',
         ...customBaseFromJsonVals,
       },
       nestFromJsonKeys = {
         'int': 'DbQueryField.parseInt(#)',
         'double': 'DbQueryField.parseDouble(#)',
         'num': 'DbQueryField.parseNum(#)',
         'bool': 'DbQueryField.parseBool(#)',
         'String': 'DbQueryField.parseString(#)',
         'ObjectId': 'DbQueryField.parseObjectId(#)',
         defaultType: '@.fromString(#)',
         ...customNestFromJsonKeys,
       },
       nestFromJsonVals = {
         'int': 'DbQueryField.parseInt(#)',
         'double': 'DbQueryField.parseDouble(#)',
         'num': 'DbQueryField.parseNum(#)',
         'bool': 'DbQueryField.parseBool(#)',
         'String': 'DbQueryField.parseString(#)',
         'ObjectId': 'DbQueryField.parseObjectId(#)',
         defaultType: '@.fromJson(#)',
         ...customNestFromJsonVals,
       };

  static String compileTemplateCode(String templateCode, String valueCode, String typeCode) {
    return templateCode.replaceAll('#', valueCode).replaceAll('@', typeCode);
  }
}

///
///代码生成器模型信息
///
class EasyCoderModelInfo {
  ///模型类输出文件名称
  final String? outputFile;

  ///模型类的import部分
  final List<String> importList;

  ///模型类的注释信息
  final List<String> classDesc;

  ///模型类的名称
  final String className;

  ///模型类的数据库表名称，默认为类名的小写下划线命名
  final String? tableName;

  ///模型类的常量字段
  final List<EasyCoderFieldInfo> constFields;

  ///模型实例的成员字段
  final List<EasyCoderFieldInfo> classFields;

  ///模型实例的扩展字段，这一部分字段不参与序列化和查询
  final List<EasyCoderFieldInfo> extraFields;

  ///自定义行
  final List<String> customLines;

  ///是否生成[constFields]中字段的[值]的国际化语言Map映射，为[true]时[constFields]的每个子项类型必须为int
  final bool constMap;

  ///是否生成[classFields]中字段的[名]的国际化语言Map映射，为[true]时[field]若为[true]则尝试生成字段名Map
  final bool fieldMap;

  ///是否生成字段辅助类
  final bool field;

  ///是否生成写入辅助类
  final bool dirty;

  ///是否生成查询辅助类
  final bool query;

  ///是否生成翻译辅助类
  final bool locale;

  EasyCoderModelInfo({
    this.outputFile,
    this.importList = const [],
    this.classDesc = const [],
    required this.className,
    this.tableName,
    this.constFields = const [],
    this.classFields = const [],
    this.extraFields = const [],
    this.customLines = const [],
    this.constMap = false,
    this.fieldMap = true,
    this.field = true,
    this.dirty = true,
    this.query = true,
    this.locale = true,
  });

  ///是否有ObjectId类型的字段
  bool get hasObjectIdField {
    return constFields.any((e) => e.type.contains('ObjectId')) || classFields.any((e) => e.type.contains('ObjectId')) || extraFields.any((e) => e.type.contains('ObjectId'));
  }

  ///获取代码的实际输出文件名称
  String get actualOutputFile {
    if (outputFile == null) {
      return '${className.replaceAllMapped(RegExp(r'(?<=[a-z])[A-Z]'), (m) => '_${m.group(0)}').toLowerCase()}.dart';
    } else {
      return outputFile!;
    }
  }

  ///获取代码的实际数据库表名称
  String get actualTableName {
    if (tableName == null) {
      return className.replaceAllMapped(RegExp(r'(?<=[a-z])[A-Z]'), (m) => '_${m.group(0)}').toLowerCase();
    } else {
      return tableName!;
    }
  }
}

///
///代码生成器字段信息
///
class EasyCoderFieldInfo {
  ///字段类型
  final String type;

  ///字段名称
  final String name;

  ///字段注释信息
  final List<String> desc;

  ///是否为保密字段
  final bool secrecy;

  ///是否可以为null
  final bool nullAble;

  ///字段默认值
  final String? defVal;

  ///常量字段映射的中文值
  final String? zhText;

  ///常量字段映射的英文值
  final String? enText;

  ///常量字段映射的颜色值
  final String? color;

  EasyCoderFieldInfo({
    required this.type,
    required this.name,
    this.desc = const [],
    this.secrecy = false,
    this.nullAble = false,
    this.defVal,
    this.zhText,
    this.enText,
    this.color,
  });
}
