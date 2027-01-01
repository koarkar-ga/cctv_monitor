enum ConnectionMode { hikPartnerPro, hikConnectTeams, deviceGateway }

class HikArea {
  final String id;
  final String name;
  const HikArea({required this.id, required this.name});
}

class HikDevice {
  final String id;
  final String name;
  final String serialNo;
  final String category;
  final String model;
  final bool online;
  final String addTime;

  const HikDevice({
    required this.id,
    required this.name,
    required this.serialNo,
    this.category = 'encodingDevice',
    this.model = '',
    this.online = true,
    this.addTime = '',
  });
}

class Camera {
  final String id;
  final String resourceId; // HCT camera resourceId
  final String devIndex; // DeviceGateway UUID or HCT deviceId
  final String deviceSerial; // HCT 9-char device serialNo
  final String name;
  final String model;
  final String protocolType; // hct | ehome | ehomeV5 | ISAPI | manual
  final int channel;
  final bool online;
  final String customRtspUrl;
  final String thumbnailUrl;

  const Camera({
    required this.id,
    this.resourceId = '',
    required this.devIndex,
    this.deviceSerial = '',
    required this.name,
    this.model = '',
    this.protocolType = 'hct',
    this.channel = 1,
    this.online = true,
    this.customRtspUrl = '',
    this.thumbnailUrl = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'resourceId': resourceId,
        'devIndex': devIndex,
        'deviceSerial': deviceSerial,
        'name': name,
        'model': model,
        'protocolType': protocolType,
        'channel': channel,
        'online': online,
        'customRtspUrl': customRtspUrl,
        'thumbnailUrl': thumbnailUrl,
      };

  factory Camera.fromJson(Map<String, dynamic> j) => Camera(
        id: '${j['id'] ?? '${j['devIndex'] ?? ''}-${j['channel'] ?? 1}'}',
        resourceId: '${j['resourceId'] ?? ''}',
        devIndex: '${j['devIndex'] ?? ''}',
        deviceSerial: '${j['deviceSerial'] ?? ''}',
        name: '${j['name'] ?? j['devName'] ?? 'Camera'}',
        model: '${j['model'] ?? j['devMode'] ?? ''}',
        protocolType: '${j['protocolType'] ?? 'hct'}',
        channel: int.tryParse('${j['channel'] ?? 1}') ?? 1,
        online: j['online'] == null ? true : '${j['online']}' != 'false',
        customRtspUrl: '${j['customRtspUrl'] ?? ''}',
        thumbnailUrl: '${j['thumbnailUrl'] ?? ''}',
      );
}

class RecordingSegment {
  final DateTime startTime;
  final DateTime endTime;
  final String playbackUri;
  final int trackId;
  final String codecType;
  final int targetType; // 0: local, 1: cloud (HCT)

  const RecordingSegment({
    required this.startTime,
    required this.endTime,
    this.playbackUri = '',
    this.trackId = 101,
    this.codecType = '',
    this.targetType = 0,
  });
}

class AlarmEvent {
  final String id;
  final String devIndex;
  final String deviceSerial;
  final int channelId;
  final String cameraId;
  final String cameraName;
  final String type;
  final String state;
  final DateTime time;
  final String description;
  final String pictureUrl;
  bool read;

  AlarmEvent({
    required this.id,
    required this.devIndex,
    this.deviceSerial = '',
    this.channelId = 1,
    required this.cameraId,
    required this.cameraName,
    required this.type,
    this.state = 'active',
    required this.time,
    this.description = '',
    this.pictureUrl = '',
    this.read = false,
  });

  String get friendlyType {
    final t = type.trim().toLowerCase();
    return switch (t) {
      'vmd' || 'motiondetect' => 'Motion Detection',
      'linedetection' => 'Line Crossing',
      'fielddetection' => 'Intrusion Detection',
      'videoloss' => 'Video Loss',
      'shelteralarm' || 'tamperdetection' => 'Video Tampering',
      'diskfull' => 'HDD Full',
      'diskerror' => 'HDD Error',
      'facedetection' => 'Face Detection',
      'regionentrance' => 'Region Entrance',
      'regionexiting' => 'Region Exiting',
      _ => type.isEmpty ? 'Alarm Event' : type,
    };
  }

  static String _xmlTag(String xml, String tag) {
    final m = RegExp('<$tag[^>]*>([^<]*)</$tag>', caseSensitive: false).firstMatch(xml);
    return (m?.group(1) ?? '').replaceAll('&amp;', '&').trim();
  }

  factory AlarmEvent.fromXml(String xml, {String fallbackSerial = ''}) {
    final serial = _xmlTag(xml, 'deviceSerial').isNotEmpty
        ? _xmlTag(xml, 'deviceSerial')
        : fallbackSerial;
    final chStr = _xmlTag(xml, 'channelID').isNotEmpty
        ? _xmlTag(xml, 'channelID')
        : _xmlTag(xml, 'dynChannelID');
    final ch = int.tryParse(chStr) ?? 1;
    final chName = _xmlTag(xml, 'channelName');
    final dtStr = _xmlTag(xml, 'triggerTime').isNotEmpty
        ? _xmlTag(xml, 'triggerTime')
        : _xmlTag(xml, 'dateTime');
    final time = DateTime.tryParse(dtStr)?.toLocal() ?? DateTime.now();
    final eventType = _xmlTag(xml, 'eventType').isNotEmpty ? _xmlTag(xml, 'eventType') : 'Alarm';
    final desc = _xmlTag(xml, 'eventDescription');
    final picUrl = _xmlTag(xml, 'url');
    return AlarmEvent(
      id: '$serial-$ch-$eventType-$dtStr-${picUrl.hashCode}',
      devIndex: '',
      deviceSerial: serial,
      channelId: ch,
      cameraId: '$serial-$ch',
      cameraName: chName.isNotEmpty && chName != '$ch' ? chName : (serial.isNotEmpty ? serial : 'Camera $ch'),
      type: eventType,
      time: time,
      description: desc,
      pictureUrl: picUrl,
    );
  }

  factory AlarmEvent.fromAlertJson(Map<String, dynamic> alert) {
    final devIndex = '${alert['devIndex'] ?? alert['deviceID'] ?? ''}';
    final serial = '${alert['deviceSerial'] ?? ''}';
    final ch = int.tryParse('${alert['channelID'] ?? alert['channelId'] ?? 1}') ?? 1;
    final dtStr = '${alert['dateTime'] ?? alert['triggerTime'] ?? alert['dataTime'] ?? alert['occurTime'] ?? ''}';
    final time = DateTime.tryParse(dtStr)?.toLocal() ?? DateTime.now();
    final type = '${alert['eventType'] ?? alert['msgType'] ?? 'event'}';
    final count = '${alert['activePostCount'] ?? alert['msgId'] ?? 1}';
    return AlarmEvent(
      id: '${devIndex.isNotEmpty ? devIndex : serial}-$ch-$type-$dtStr-$count',
      devIndex: devIndex,
      deviceSerial: serial,
      channelId: ch,
      cameraId: '${devIndex.isNotEmpty ? devIndex : serial}-$ch',
      cameraName: '${alert['channelName'] ?? (serial.isNotEmpty ? serial : (devIndex.isEmpty ? 'Gateway' : devIndex))}',
      type: type,
      state: '${alert['eventState'] ?? 'active'}',
      time: time,
      description: '${alert['eventDescription'] ?? alert['msgData'] ?? ''}',
      pictureUrl: '${alert['pictureUrl'] ?? alert['picUrl'] ?? ''}',
    );
  }
}
