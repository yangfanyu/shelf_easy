import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:mime/mime.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart';
import 'package:shelf_gzip/shelf_gzip.dart';
import 'package:shelf_multipart/shelf_multipart.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_static/shelf_static.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'easy_class.dart';
import 'easy_client.dart';

///websocket服务器心跳循环监听器
typedef ServerHeartListener = void Function(int totalSocket, int totalSession);

///websocket会话关闭监听器
typedef SessionCloseListener = void Function(EasyServerSession session, int? code, String? reason);

///http请求时，根据请求头easy-security-identity的值获取用户的token
typedef HttpTokenConverter = Future<String> Function(String identity);

///http路由处理方法
typedef HttpRouteHandler = Future<EasyPacket?> Function(Request request, EasyPacket packet);

///http上传处理方法
typedef HttpUploadHandler = Future<EasyPacket?> Function(Request request, EasyPacket packet, List<File> files);

///http下载处理方法
typedef HttpDownloadHandler = Future<Stream<List<int>>?> Function(Request request, EasyPacket packet);

///websocket路由处理方法
typedef WebsocketRouteHandler = Future<EasyPacket?> Function(EasyServerSession session, EasyPacket packet);

///websocket远程路由处理方法
typedef WebsocketMessageCustomer = Map<String, dynamic> Function(String? uid, Map<String, dynamic>? data);

///集群节点分配函数
typedef ClusterClientDispatcher = int Function(String cluster, String? ucid, Map<String, dynamic>? data);

///
///服务器
///
class EasyServer extends EasyLogger {
  ///配置信息
  final EasyServerConfig _config;

  ///集群连接客户端
  final Map<String, List<EasyClient>> _clusterClientMap;

  ///websocket路由方法
  final Map<String, WebsocketRouteHandler> _websocketRouteMap;

  ///websocket远程方法
  final Map<String, WebsocketRouteHandler> _websoketRemoteMap;

  ///全部websocket的session，每个websocket对应一个session, 包括未绑定用户信息的session
  final Map<int, EasyServerSession> _websoketMap;

  ///websocket已绑定用户信息的session
  final Map<String, EasyServerSession> _websoketSessionMap;

  ///websocket自定义消息推送组（如：聊天室、游戏房间等）
  final Map<String, Map<int, EasyServerSession>> _websoketChannelMap;

  ///websocket服务心跳循环的监听器
  ServerHeartListener? _serverHeartListener;

  ///websocket会话关闭的监听器
  SessionCloseListener? _sessionCloseListener;

  ///心跳计时器
  Timer? _ticker;

  ///http服务器
  HttpServer? _server;

  ///http请求路由
  Router? _router;

  ///读取配置信息
  EasyServerConfig get config => _config;

  ///读取全部已绑定用户信息的session的uid集合
  Iterable<String> get sessionKeys => _websoketSessionMap.keys;

  EasyServer({required EasyServerConfig config})
    : _config = config,
      _clusterClientMap = {},
      _websocketRouteMap = {},
      _websoketRemoteMap = {},
      _websoketMap = {},
      _websoketSessionMap = {},
      _websoketChannelMap = {},
      super(
        logger: config.logger,
        logLevel: config.logLevel,
        logTag: config.logTag ?? '${config.sslEnable ? 'ssl-server://' : 'server://'}${config.host}:${config.port}',
        logFilePath: config.logFilePath,
        logFileBackup: config.logFileBackup,
        logFileMaxBytes: config.logFileMaxBytes,
      ) {
    if (_config.heart < 30 * 1000) throw EasyException('_config.heart < 30 * 1000');
    if (_config.timeout < _config.heart * 2) throw EasyException('_config.timeout < _config.heart * 2');
    if (_config.reqIdCache < 16) throw EasyException('_config.reqIdCache < 16');
  }

  ///设置事件监听器
  void setListener({ServerHeartListener? serverHeartListener, SessionCloseListener? sessionCloseListener}) {
    _serverHeartListener = serverHeartListener;
    _sessionCloseListener = sessionCloseListener;
  }

  ///挂载http服务的自定义的ALL请求路由，调用过此方法后过启动为web服务器
  void all(String route, Function handler) {
    _router ??= Router();
    _router?.all(route, handler);
  }

  ///挂载http服务的自定义的GET请求路由，调用过此方法后过启动为web服务器
  void get(String route, Function handler) {
    _router ??= Router();
    _router?.get(route, handler);
  }

  ///挂载http服务的自定义的POST请求路由，调用过此方法后过启动为web服务器
  void post(String route, Function handler) {
    _router ??= Router();
    _router?.post(route, handler);
  }

  ///挂载http服务的自定义的静态文件路由，调用过此方法后过启动为web服务器
  void mount(String route, String path, {bool serveFilesOutsidePath = false, String? defaultDocument, bool listDirectories = false, bool useHeaderBytesForContentType = false, MimeTypeResolver? contentTypeResolver, FutureOr<String?> Function(File, FileStat)? generateETag, Duration? maxAge}) {
    _router ??= Router();
    _router?.mount(
      route,
      createStaticHandler(
        path,
        serveFilesOutsidePath: serveFilesOutsidePath,
        defaultDocument: defaultDocument,
        listDirectories: listDirectories,
        useHeaderBytesForContentType: useHeaderBytesForContentType,
        contentTypeResolver: contentTypeResolver,
        generateETag: generateETag,
        maxAge: maxAge,
      ),
    );
  }

  ///设置http服务的AES加密通讯的动态请求路由，调用过此方法后过启动为web服务器
  void httpRoute(String route, HttpRouteHandler handler, {HttpTokenConverter? tokenConverter, Map<String, Object>? responseHeaders}) {
    _router ??= Router();
    _router?.post(route, (Request request) async {
      logTrace(['_onHttpRoute <=', request.headers]);
      //合并二进制包
      final requestBytes = <int>[];
      if (_config.binary) {
        final requestBytesList = await request.read().toList();
        for (var element in requestBytesList) {
          requestBytes.addAll(element);
        }
        if (requestBytesList.length > 1) {
          logTrace(['_onHttpRoute <= requestBytesList.length is ${requestBytesList.length}, so merge to one list.']);
        }
      }
      //解析请求数据
      final requestData = _config.binary ? Uint8List.fromList(requestBytes) : await request.readAsString();
      logTrace(['_onHttpRoute <=', requestData]);
      final requestUid = (request.headers['easy-security-identity'] ?? '').trim();
      final requestToken = (tokenConverter == null || requestUid.isEmpty) ? null : await tokenConverter(requestUid);
      final requestPacket = EasySecurity.decrypt(requestData, requestToken ?? _config.pwd);
      if (requestPacket == null) {
        logError(['_onHttpRoute <=', requestData, requestUid, requestToken, requestPacket]);
        return Response.internalServerError(headers: responseHeaders);
      }
      logDebug(['_onHttpRoute <<<<<<', requestPacket]);
      //路由响应数据
      final responsePacket = await handler(request, requestPacket) ?? requestPacket.responseOk();
      logDebug(['_onHttpRoute >>>>>>', responsePacket]);
      final responseData = EasySecurity.encrypt(responsePacket, requestToken ?? _config.pwd, _config.binary);
      if (responseData == null) {
        logError(['_onHttpRoute =>', responsePacket, responseData]);
        return Response.internalServerError(headers: responseHeaders);
      }
      logTrace(['_onHttpRoute =>', responseData]);
      return Response.ok(responseData, headers: {'content-type': _config.binary ? 'application/octet-stream' : 'text/plain'}..addAll(responseHeaders ?? {}));
    });
  }

  ///设置http服务的AES加密通讯的文件上传路由，调用过此方法后过启动为web服务器
  void httpUpload(String route, HttpUploadHandler handler, {required String Function() destinationFolder, int maxBytesSize = 10 * 1024 * 1024, HttpTokenConverter? tokenConverter, Map<String, Object>? responseHeaders}) {
    _router ??= Router();
    _router?.post(route, (Request request) async {
      logTrace(['_onHttpUpload <=', request.headers]);
      //读取表单数据
      var requestBytesSize = 0;
      final requestBytesList = <Uint8List>[];
      final requestMediaTypes = <EasyMediaType>[];
      if (request.multipart() case var multipart?) {
        await for (final part in multipart.parts) {
          final chunks = <List<int>>[];
          await for (final chunk in part) {
            requestBytesSize += chunk.length; //边读边累加总大小检查
            if (requestBytesSize > maxBytesSize) {
              logError(['_onHttpUpload <=', 'requestBytesSize > $maxBytesSize']);
              return Response.badRequest(headers: responseHeaders);
            }
            chunks.add(chunk);
          }
          requestBytesList.add(Uint8List.fromList([for (final c in chunks) ...c]));
          requestMediaTypes.add(EasyMediaType.fromMimeType(part.headers['content-type']));
        }
        logTrace(['_onHttpUpload <=', requestBytesList.first]);
      } else {
        logError(['_onHttpUpload <=', request.headers]);
        return Response.internalServerError(headers: responseHeaders);
      }
      //解析请求数据
      final requestUid = (request.headers['easy-security-identity'] ?? '').trim();
      final requestToken = (tokenConverter == null || requestUid.isEmpty) ? null : await tokenConverter(requestUid);
      final requestPacket = EasySecurity.decrypt(requestBytesList.first, requestToken ?? _config.pwd);
      final requestFiles = <File>[];
      for (var i = 1; i < requestBytesList.length; i++) {
        final file = File('${destinationFolder()}/${EasySecurity.uuid.v4()}.${requestMediaTypes[i].mediaExtension.extensionName}');
        requestFiles.add(file);
      }
      if (requestPacket == null) {
        logError(['_onHttpUpload <=', requestUid, requestToken, requestPacket, requestFiles]);
        return Response.internalServerError(headers: responseHeaders);
      }
      logDebug(['_onHttpUpload <<<<<<', requestPacket, '\n', requestFiles]);
      //路由响应数据
      final responsePacket = await handler(request, requestPacket, requestFiles) ?? requestPacket.responseOk();
      logDebug(['_onHttpUpload >>>>>>', responsePacket]);
      if (responsePacket.ok) {
        for (var i = 0; i < requestFiles.length; i++) {
          final file = requestFiles[i];
          await file.create(recursive: true); //异步等待，避免同步傻等阻塞事件循环
          await file.writeAsBytes(requestBytesList[i + 1]); //异步等待，避免同步傻等阻塞事件循环
        }
      }
      final responseData = EasySecurity.encrypt(responsePacket, requestToken ?? _config.pwd, _config.binary);
      if (responseData == null) {
        logError(['_onHttpUpload =>', responsePacket, responseData]);
        return Response.internalServerError(headers: responseHeaders);
      }
      logTrace(['_onHttpUpload =>', responseData]);
      return Response.ok(responseData, headers: {'content-type': _config.binary ? 'application/octet-stream' : 'text/plain'}..addAll(responseHeaders ?? {}));
    });
  }

  ///设置http服务的AES加密通讯的文件下载路由，调用过此方法后过启动为web服务器
  void httpDownload(String route, HttpDownloadHandler handler, {HttpTokenConverter? tokenConverter, Map<String, Object>? responseHeaders}) {
    _router ??= Router();
    _router?.post(route, (Request request) async {
      logTrace(['_onHttpDownload <=', request.headers]);
      //合并二进制包
      final requestBytes = <int>[];
      if (_config.binary) {
        final requestBytesList = await request.read().toList();
        for (var element in requestBytesList) {
          requestBytes.addAll(element);
        }
        if (requestBytesList.length > 1) {
          logTrace(['_onHttpDownload <= requestBytesList.length is ${requestBytesList.length}, so merge to one list.']);
        }
      }
      //解析请求数据
      final requestData = _config.binary ? Uint8List.fromList(requestBytes) : await request.readAsString();
      logTrace(['_onHttpDownload <=', requestData]);
      final requestUid = (request.headers['easy-security-identity'] ?? '').trim();
      final requestToken = (tokenConverter == null || requestUid.isEmpty) ? null : await tokenConverter(requestUid);
      final requestPacket = EasySecurity.decrypt(requestData, requestToken ?? _config.pwd);
      if (requestPacket == null) {
        logError(['_onHttpDownload <=', requestData, requestUid, requestToken, requestPacket]);
        return Response.internalServerError(headers: responseHeaders);
      }
      logDebug(['_onHttpDownload <<<<<<', requestPacket]);
      //路由响应数据
      final responseStream = await handler(request, requestPacket);
      logDebug(['_onHttpDownload >>>>>>', responseStream]);
      if (responseStream == null) {
        logError(['_onHttpDownload =>', responseStream]);
        return Response.internalServerError(headers: responseHeaders);
      }
      logTrace(['_onHttpDownload =>', responseStream]);
      return Response.ok(responseStream, headers: {'content-type': 'application/octet-stream'}..addAll(responseHeaders ?? {}));
    });
  }

  ///设置websocket服务的AES加密通讯的路由监听器
  void websocketRoute(String route, WebsocketRouteHandler handler) => _websocketRouteMap[route] = handler;

  ///设置websocket服务的MD5签名校验的远程监听器
  void websocketRemote(String route, WebsocketRouteHandler handler) => _websoketRemoteMap[route] = handler;

  ///关闭[uid]对应的session
  void kickoutUser(String uid) {
    final session = _websoketSessionMap[uid];
    if (session == null) return;
    logDebug(['kickoutUser =>', session.info]);
    unbindUser(session); //解绑uid对应的旧session（此步骤务必在close之前执行，否则close异步事件中，会将uid对应的新session移除掉）
    session.close(EasyConstant.serverCloseByKickoutError.code, EasyConstant.serverCloseByKickoutError.desc); //关闭旧的session
  }

  ///绑定用户信息到session。[token]是数据加解密密钥，为null时，使用[EasyServerConfig.pwd]进行加解密
  void bindUser(EasyServerSession session, String uid, {required String? token, bool closeold = false}) {
    //旧session处理
    final sessionOld = _websoketSessionMap[uid];
    if (sessionOld != null) {
      unbindUser(sessionOld); //解绑uid对应的旧session（此步骤务必在close之前执行，否则close异步事件中，会将uid对应的新session移除掉）
      if (closeold) sessionOld.close(EasyConstant.serverCloseByNewbindError.code, EasyConstant.serverCloseByNewbindError.desc); //关闭旧的session
    }
    //新session处理
    unbindUser(session); //新session解绑旧的用户信息
    session.bindUser(uid, token: token); //新session绑定新的用户信息
    _websoketSessionMap[uid] = session; //新session绑定到_websoketSessionMap
    logDebug(['bindUser =>', session.info]);
  }

  ///解绑session的用户信息
  void unbindUser(EasyServerSession session) {
    if (!session.isBinded()) return;
    logDebug(['unbindUser =>', session.info]);
    _websoketSessionMap.remove(session.uid); //从_websoketSessionMap中移除
    session.unbindUser(); //在从_websoketSessionMap中移除后调用
  }

  ///加入本节点的某个消息推送组
  void joinChannel(EasyServerSession session, String cid) {
    final channel = _websoketChannelMap[cid] ?? {};
    channel[session.id] = session;
    session.joinChannel(cid);
    _websoketChannelMap[cid] = channel;
    logDebug(['joinChannel =>', session.info, cid]);
  }

  ///退出本节点的某个消息推送组
  void quitChannel(EasyServerSession session, String cid) {
    final channel = _websoketChannelMap[cid];
    if (channel == null) return;
    channel.remove(session.id);
    session.quitChannel(cid);
    if (channel.isEmpty) _websoketChannelMap.remove(cid);
    logDebug(['quitChannel =>', session.info, cid]);
  }

  ///删除本节点的某个消息推送组
  void deleteChannel(String cid) {
    final channel = _websoketChannelMap[cid];
    if (channel == null) return;
    channel.forEach((id, session) => session.quitChannel(cid));
    _websoketChannelMap.remove(cid);
    logDebug(['deleteChannel =>', cid]);
  }

  ///推送初始化消息到本节点的指定session
  void pushInitiate(EasyServerSession session) {
    final packet = EasyPacket.pushdata(route: EasyConstant.routeInitiate, data: null);
    logDebug(['pushInitiate >>>>>>', session.info, packet]);
    session.send(EasySecurity.encrypt(packet, session.token ?? _config.pwd, _config.binary));
  }

  ///推送心跳包消息到本节点的指定session
  void pushHeartick(EasyServerSession session, EasyPacket heartick) {
    final packet = EasyPacket.pushresp(route: EasyConstant.routeHeartick, id: heartick.id, code: heartick.code, desc: heartick.desc, data: heartick.data);
    logTrace(['pushHeartick >>>>>>', session.info, packet]);
    session.send(EasySecurity.encrypt(packet, session.token ?? _config.pwd, _config.binary));
  }

  ///响应本节点的某个session的请求
  void pushResponse(EasyServerSession session, EasyPacket request, {required EasyPacket response}) {
    final packet = EasyPacket.pushresp(route: EasyConstant.routeResponse, id: request.id, code: response.code, desc: response.desc, data: response.data);
    logDebug(['pushResponse >>>>>>', session.info, packet]);
    session.send(EasySecurity.encrypt(packet, session.token ?? _config.pwd, _config.binary));
  }

  ///推送消息到本节点的某个session
  void pushSession(String uid, {required String route, Map<String, dynamic>? data}) {
    final session = _websoketSessionMap[uid];
    if (session == null) return;
    final packet = EasyPacket.pushdata(route: route, data: data);
    logDebug(['pushSession >>>>>>', session.info, packet]);
    session.send(EasySecurity.encrypt(packet, session.token ?? _config.pwd, _config.binary));
  }

  ///推送消息到本节点的某批session
  void pushSessionBatch(List<String> uids, {required String route, Map<String, dynamic>? data}) {
    final packet = EasyPacket.pushdata(route: route, data: data);
    logDebug(['pushSessionBatch >>>>>>', uids, packet]);
    for (var uid in uids) {
      final session = _websoketSessionMap[uid];
      if (session != null) {
        session.send(EasySecurity.encrypt(packet, session.token ?? _config.pwd, _config.binary));
      }
    }
  }

  ///推送消息到本节点的某个消息推送组
  void pushChannel(String cid, {required String route, Map<String, dynamic>? data}) {
    final channel = _websoketChannelMap[cid];
    if (channel == null) return;
    final packet = EasyPacket.pushdata(route: route, data: data);
    logDebug(['pushChannel >>>>>>', cid, packet]);
    channel.forEach((id, session) {
      session.send(EasySecurity.encrypt(packet, session.token ?? _config.pwd, _config.binary));
    });
  }

  ///推送消息到本节点的某个消息推送组，每个成员的数据都进过差异处理
  void pushChannelCustom(String cid, {required String route, Map<String, dynamic>? data, required WebsocketMessageCustomer customer}) {
    final channel = _websoketChannelMap[cid];
    if (channel == null) return;
    channel.forEach((id, session) {
      final packet = EasyPacket.pushdata(route: route, data: customer(session.uid, data));
      logDebug(['pushChannelCustom >>>>>>', cid, packet]);
      session.send(EasySecurity.encrypt(packet, session.token ?? _config.pwd, _config.binary));
    });
  }

  ///推送消息到本节点的session，[binded]为true时只推送给已经绑定过用户信息的session，[binded]为false时推送到所有的session
  void broadcast({required String route, Map<String, dynamic>? data, bool binded = true}) {
    final packet = EasyPacket.pushdata(route: route, data: data);
    logDebug(['broadcast >>>>>>', binded, packet]);
    if (binded) {
      _websoketSessionMap.forEach((uid, session) {
        session.send(EasySecurity.encrypt(packet, session.token ?? _config.pwd, _config.binary));
      });
    } else {
      _websoketMap.forEach((id, session) {
        session.send(EasySecurity.encrypt(packet, session.token ?? _config.pwd, _config.binary));
      });
    }
  }

  ///推送消息到集群的某个session，[dispatcher]为null时，对该集群的全部节点进行遍历发送
  void pushClusterSession(String cluster, {required String route, Map<String, dynamic>? data, required String ucid, ClusterClientDispatcher? dispatcher}) {
    final clientList = _clusterClientMap[cluster];
    if (clientList == null) return;
    final packet = EasyPacket.pushsign(_config.secret, route: route, data: data, ucid: ucid);
    if (dispatcher != null) {
      final client = clientList[dispatcher(cluster, ucid, data)];
      logDebug(['pushClusterSession >>>>>>', cluster, client.websocketUrl, packet]);
      client.websocketRequest(EasyConstant.routeInnerP2P, data: packet.toJson(), waitCompleter: false);
    } else {
      for (var client in clientList) {
        logDebug(['pushClusterSession >>>>>>', cluster, client.websocketUrl, packet]);
        client.websocketRequest(EasyConstant.routeInnerP2P, data: packet.toJson(), waitCompleter: false);
      }
    }
  }

  ///推送消息到集群的某个消息推送组，[dispatcher]为null时，对该集群的全部节点进行遍历发送
  void pushClusterChannel(String cluster, {required String route, Map<String, dynamic>? data, required String ucid, ClusterClientDispatcher? dispatcher}) {
    final clientList = _clusterClientMap[cluster];
    if (clientList == null) return;
    final packet = EasyPacket.pushsign(_config.secret, route: route, data: data, ucid: ucid);
    if (dispatcher != null) {
      final client = clientList[dispatcher(cluster, ucid, data)];
      logDebug(['pushClusterChannel >>>>>>', cluster, client.websocketUrl, packet]);
      client.websocketRequest(EasyConstant.routeInnerGRP, data: packet.toJson(), waitCompleter: false);
    } else {
      for (var client in clientList) {
        logDebug(['pushClusterChannel >>>>>>', cluster, client.websocketUrl, packet]);
        client.websocketRequest(EasyConstant.routeInnerGRP, data: packet.toJson(), waitCompleter: false);
      }
    }
  }

  ///推送消息到集群的session，对该集群的全部节点进行遍历发送，[binded]为true时只推送给已经绑定过用户信息的session，[binded]为false时推送到所有的session
  void clusterBroadcast(String cluster, {required String route, Map<String, dynamic>? data, bool binded = true}) {
    final clientList = _clusterClientMap[cluster];
    if (clientList == null) return;
    final packet = EasyPacket.pushsign(_config.secret, route: route, data: data, ucid: binded.toString());
    for (var client in clientList) {
      logDebug(['clusterBroadcast >>>>>>', cluster, client.websocketUrl, packet]);
      client.websocketRequest(EasyConstant.routeInnerALL, data: packet.toJson(), waitCompleter: false);
    }
  }

  ///集群节点间远程路由异步调用，[dispatcher]为null时，从该集群的全部节点中随机选择一个节点
  void callRemote(String cluster, {required String route, Map<String, dynamic>? data, String? ucid, ClusterClientDispatcher? dispatcher}) {
    final clientList = _clusterClientMap[cluster];
    if (clientList == null) return;
    final packet = EasyPacket.pushsign(_config.secret, route: route, data: data, ucid: ucid);
    final client = clientList[dispatcher == null ? Random().nextInt(clientList.length) : dispatcher(cluster, ucid, data)];
    logDebug(['callRemote >>>>>>', cluster, client.websocketUrl, packet]);
    client.websocketRequest(EasyConstant.routeInnerRMC, data: packet.toJson(), waitCompleter: false);
  }

  ///集群节点间远程路由异步调用，并返回结果，[dispatcher]为null时，从该集群的全部节点中随机选择一个节点
  Future<EasyPacket> callRemoteForResult(String cluster, {required String route, Map<String, dynamic>? data, String? ucid, ClusterClientDispatcher? dispatcher}) {
    final clientList = _clusterClientMap[cluster];
    if (clientList == null) return Future.value(EasyConstant.serverCloseBySocketError);
    final packet = EasyPacket.pushsign(_config.secret, route: route, data: data, ucid: ucid);
    final client = clientList[dispatcher == null ? Random().nextInt(clientList.length) : dispatcher(cluster, ucid, data)];
    logDebug(['callRemoteForResult >>>>>>', cluster, client.websocketUrl, packet]);
    return client.websocketRequest(EasyConstant.routeInnerRMC, data: packet.toJson(), waitCompleter: true);
  }

  ///开启服务器，当设置过http路由时启动为web服务器。否则启动为websocket服务器
  Future<void> start() {
    final completer = Completer();
    //连接器
    _config.clusterLinksConfigs.forEach((cluster, serverList) {
      final clientList = <EasyClient>[];
      for (var server in serverList) {
        clientList.add(
          EasyClient(
            config: EasyClientConfig(
              logger: _config.logger,
              logLevel: _config.logLevel,
              logTag: '$logTag [${server.websocketUrl}]',
              logFilePath: _config.logFilePath,
              logFileBackup: _config.logFileBackup,
              logFileMaxBytes: _config.logFileMaxBytes,
              host: server.host,
              port: server.port,
              pwd: server.pwd,
              binary: server.binary,
              timeout: 15 * 1000, //客户端默认值的一半
              heartick: server.heart ~/ 1000, //与服务器检测周期保持一致
              conntick: 3, //客户端默认值的一半
              sslEnable: server.sslEnable,
            ),
          ),
        );
      }
      if (clientList.isNotEmpty) {
        _clusterClientMap[cluster] = clientList;
      }
    });
    //处理器
    var handler = _httpRequestLogger()
        .addMiddleware(
          createMiddleware(
            requestHandler: (request) => (request.method == 'OPTIONS') ? Response.ok(null, headers: _config.httpHeaders) : null,
            responseHandler: (response) => response.change(headers: _config.httpHeaders),
          ),
        )
        .addMiddleware(
          createGzipMiddleware(
            minimalGzipContentLength: _config.gzipMinBytes,
            alreadyCompressedContentType: (contentType) => _config.gzipNotContentTypes.contains(contentType.toLowerCase().trim()) || isAlreadyCompressedContentType(contentType),
            compressionLevel: _config.gzipLevel,
          ),
        )
        .addHandler(
          (request) => _router != null ? _router!(request) : webSocketHandler((websocket, subprotocol) => _onWebSocketConnect(websocket, request))(request),
        );
    serve(
          handler,
          _config.host == 'anyIPv4' ? InternetAddress.anyIPv4 : (_config.host == 'anyIPv6' ? InternetAddress.anyIPv6 : _config.host),
          _config.port,
          securityContext: _config.sslEnable
              ? (SecurityContext()
                  ..usePrivateKey(_config.sslKeyFile!, password: _config.sslKeyPasswd)
                  ..useCertificateChain(_config.sslCerFile!, password: _config.sslCerPasswd))
              : null,
          backlog: _config.backlog,
          shared: _config.isolateInstances > 1,
          poweredByHeader: _config.xPoweredByHeader,
        )
        .then((server) {
          if (_router != null) {
            logInfo(['web server is listening...']);
          } else {
            logInfo(['websocket server is listening...']);
          }
          //保存http服务器实例
          _server = server;
          //连接关联的集群节点
          _clusterClientMap.forEach((cluster, clientList) {
            for (var client in clientList) {
              client.connect(now: false);
            }
          });
          //开启心跳循环
          if (_router == null) {
            _ticker = Timer.periodic(Duration(milliseconds: _config.heart), (timer) => _onServerHeart());
          }
          //启动完成
          completer.complete();
        })
        .catchError((error, stack) {
          if (_router != null) {
            logError(['web server cannot start!!!', error, '\n', stack]);
          } else {
            logError(['websocket server cannot start!!!', error, '\n', stack]);
          }
          if (!completer.isCompleted) completer.completeError(error, stack);
        });
    return completer.future;
  }

  ///关闭服务器
  Future<void> close() async {
    final completer = Completer();
    //销毁心跳循环
    _ticker?.cancel();
    _ticker = null;
    //断开集群连接
    final allClientList = <EasyClient>[];
    _clusterClientMap.forEach((cluster, clientList) => allClientList.addAll(clientList));
    for (var client in allClientList) {
      await client.destroy();
    }
    //关闭server
    _server
        ?.close(force: true)
        .then((value) {
          if (_router != null) {
            logInfo(['web server was closed.']);
          } else {
            logInfo(['websocket server was closed.']);
          }
          //释放http服务器实例
          _server = null;
          //关闭完成
          completer.complete();
        })
        .catchError((error, stack) {
          if (_router != null) {
            logError(['web server cannot close!!!', error, '\n', stack]);
          } else {
            logError(['websocket server cannot close!!!', error, '\n', stack]);
          }
          if (!completer.isCompleted) completer.completeError(error, stack);
        });
    return completer.future;
  }

  ///获取请求的ip地址
  String getRequestIp(Request request) {
    try {
      logTrace(['getRequestIp =>', request.headers]);
      return request.headers[_config.reqIpHeader] ?? (request.context['shelf.io.connection_info'] as HttpConnectionInfo?)?.remoteAddress.address ?? '0.0.0.0';
    } catch (error, stack) {
      logError(['getRequestIp =>', error, '\n', stack]);
      return '0.0.0.0';
    }
  }

  void _onServerHeart() {
    final expiredSessions = <EasyServerSession>[];
    _websoketMap.forEach((id, session) {
      if (session.isExpired(_config.timeout)) {
        expiredSessions.add(session); //收集超时的连接，session.close会触发done事件，导致迭代的时候同时发生删除，所以需要先收集后关闭
      }
    });
    for (var session in expiredSessions) {
      session.close(EasyConstant.serverCloseByTimeoutError.code, EasyConstant.serverCloseByTimeoutError.desc); //清除超时的连接
    }
    logInfo(['_onServerHeart => total', _websoketMap.length, 'socket, total', _websoketSessionMap.length, 'session']);
    //回调上层绑定的监听器
    if (_serverHeartListener != null) _serverHeartListener!(_websoketMap.length, _websoketSessionMap.length);
  }

  void _onWebSocketConnect(WebSocketChannel websocket, Request request) {
    final session = EasyServerSession(socket: websocket, ip: getRequestIp(request));
    _websoketMap[session.id] = session; //绑定到_socketMap
    websocket.stream.listen(
      (data) {
        logTrace(['_onWebSocketData <=', session.info, data]);
        _onWebSocketMessage(session, data);
      },
      onError: (Object error, StackTrace stack) {
        logError(['_onWebSocketError =>', session.info, error, '\n', stack]);
        session.close(EasyConstant.serverCloseBySocketError.code, EasyConstant.serverCloseBySocketError.desc);
      },
      onDone: () {
        logDebug(['_onWebSocketDone =>', session.info, session.closeCode, session.closeReason]);
        //回调上层绑定的监听器
        if (_sessionCloseListener != null) _sessionCloseListener!(session, session.closeCode, session.closeReason);
        //统一进行内存清理操作
        session.eachChannel((cid) => quitChannel(session, cid)); //退出已加入的所有分组
        unbindUser(session); //可能已经绑定了用户信息，需要进行解绑操作
        _websoketMap.remove(session.id); //从_socketMap中移除
      },
      cancelOnError: false,
    );
    logDebug(['_onWebSocketOpen =>', session.info]);
    pushInitiate(session);
  }

  void _onWebSocketMessage(EasyServerSession session, dynamic data) {
    final watch = Stopwatch()..start();
    //解析数据包
    final packet = EasySecurity.decrypt(data, session.token ?? _config.pwd);
    if (packet == null) {
      logError(['_onWebSocketMessage <<<<<<', session.info, EasyConstant.serverCloseByParseError.codeDesc, packet]);
      session.close(EasyConstant.serverCloseByParseError.code, EasyConstant.serverCloseByParseError.desc);
      return;
    }
    //校验重复包
    if (session.isRepeat(packet.id, _config.reqIdCache)) {
      logError(['_onWebSocketMessage <<<<<<', session.info, EasyConstant.serverCloseByRepeatError.codeDesc, packet]);
      session.close(EasyConstant.serverCloseByRepeatError.code, EasyConstant.serverCloseByRepeatError.desc);
      return;
    }
    //收到心跳包
    if (packet.route == EasyConstant.routeHeartick) {
      logTrace(['_onWebSocketMessage <<<<<<', session.info, packet]);
      session.heartick(); //更新本次心跳时间戳
      pushHeartick(session, packet); //反馈心跳包
      return;
    }
    //集群内部包
    if (packet.route == EasyConstant.routeInnerP2P || packet.route == EasyConstant.routeInnerGRP || packet.route == EasyConstant.routeInnerALL || packet.route == EasyConstant.routeInnerRMC) {
      try {
        //校验子数据包签名
        final child = EasyPacket.fromJson(packet.data!);
        if (child.isSignError(_config.secret)) {
          logError(['_onWebSocketMessage <<<<<<', session.info, EasyConstant.serverCloseBySignatureError.codeDesc, packet]);
          session.close(EasyConstant.serverCloseBySignatureError.code, EasyConstant.serverCloseBySignatureError.desc);
          return;
        }
        //集群P2P包
        if (packet.route == EasyConstant.routeInnerP2P) {
          logDebug(['_onWebSocketMessage <<<<<<', session.info, packet]);
          pushSession(child.ucid!, route: child.route, data: child.data);
          return;
        }
        //集群GRP包
        if (packet.route == EasyConstant.routeInnerGRP) {
          logDebug(['_onWebSocketMessage <<<<<<', session.info, packet]);
          pushChannel(child.ucid!, route: child.route, data: child.data);
          return;
        }
        //集群ALL包
        if (packet.route == EasyConstant.routeInnerALL) {
          logDebug(['_onWebSocketMessage <<<<<<', session.info, packet]);
          broadcast(route: child.route, data: child.data, binded: child.ucid! == 'true');
          return;
        }
        //集群RMC包
        final remote = _websoketRemoteMap[child.route];
        if (remote == null) {
          logError(['_onWebSocketMessage <<<<<<', session.info, EasyConstant.serverCloseByRemoteNotRound.codeDesc, packet]);
          session.close(EasyConstant.serverCloseByRemoteNotRound.code, EasyConstant.serverCloseByRemoteNotRound.desc);
          return;
        } else {
          logDebug(['_onWebSocketMessage <<<<<<', session.info, packet]);
          remote(session, child)
              .then((response) {
                if (response == null) {
                  logInfo(['_onWebSocketRequest =>', session.info, 'REMOTE', watch.elapsed, child.route]);
                } else {
                  pushResponse(session, packet, response: response);
                  logInfo(['_onWebSocketRequest =>', session.info, 'REMOTE', response.code, watch.elapsed, child.route]);
                }
              })
              .catchError((error, stack) {
                logError(['_onWebSocketRequest =>', session.info, 'REMOTE', watch.elapsed, child.route, error, '\n', stack]);
              });
          return;
        }
      } catch (error, stack) {
        logError(['_onWebSocketMessage <<<<<<', session.info, EasyConstant.serverCloseByParseError.codeDesc, packet, error, '\n', stack]);
        session.close(EasyConstant.serverCloseByParseError.code, EasyConstant.serverCloseByParseError.desc);
        return;
      }
    }
    //自定义路由
    final route = _websocketRouteMap[packet.route];
    if (route == null) {
      logError(['_onWebSocketMessage <<<<<<', session.info, EasyConstant.serverCloseByRouteNotFound.codeDesc, packet]);
      session.close(EasyConstant.serverCloseByRouteNotFound.code, EasyConstant.serverCloseByRouteNotFound.desc);
      return;
    } else {
      logDebug(['_onWebSocketMessage <<<<<<', session.info, packet]);
      route(session, packet)
          .then((response) {
            if (response == null) {
              logInfo(['_onWebSocketRequest =>', session.info, 'ROUTE', watch.elapsed, packet.route]);
            } else {
              pushResponse(session, packet, response: response);
              logInfo(['_onWebSocketRequest =>', session.info, 'ROUTE', response.code, watch.elapsed, packet.route]);
            }
          })
          .catchError((error, stack) {
            logError(['_onWebSocketRequest =>', session.info, 'ROUTE', watch.elapsed, packet.route, error, '\n', stack]);
          });
      return;
    }
  }

  Middleware _httpRequestLogger() {
    return (innerHandler) {
      return (request) {
        final watch = Stopwatch()..start();
        String requestUid = (request.headers['easy-security-identity'] ?? '').trim();
        requestUid = requestUid.isEmpty ? 'uid' : requestUid;
        return Future.sync(() => innerHandler(request)).then(
          (response) {
            logInfo(['_onHttpRequest =>', '[${getRequestIp(request)} $requestUid]', request.method, response.statusCode, watch.elapsed, request.requestedUri.path, request.requestedUri.query]);
            return response;
          },
          onError: (Object error, StackTrace stack) {
            if (error is HijackException) throw error; //这一行不能去掉，否则启动时报错
            logError(['_onHttpRequest =>', '[${getRequestIp(request)}] $requestUid', request.method, watch.elapsed, request.requestedUri.path, request.requestedUri.query, error, '\n', stack]);
            throw error;
          },
        );
      };
    };
  }
}
