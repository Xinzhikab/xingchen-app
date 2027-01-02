import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:xingchen/douyin/douyin_models.dart';

const videoId = '7123456789012345678';
const otherId = '7123456789012345679';
const videoUrl = 'https://www.douyin.com/video/$videoId';
const playSource = DouyinPlaySource(
  label: '高清',
  url: 'https://media.example/video.mp4',
  width: 1080,
  height: 1920,
  bitrate: 2000,
);
const videoDetail = DouyinVideoDetail(
  awemeId: videoId,
  title: '合成作品',
  author: '合成作者',
  cover: '',
  durationSec: 15,
  sources: [playSource],
);

Map<String, Object> videoJson({String id = videoId, bool sources = true}) => {
  'aweme_id': id,
  'desc': '合成作品',
  'author': {'nickname': '合成作者'},
  'video': {
    'duration': 15001,
    'width': 1080,
    'height': 1920,
    'cover': {
      'url_list': ['http://image.example/cover.jpg'],
    },
    if (sources) ...{
      'play_addr': {
        'url_list': ['http://media.example/playwm/video.mp4'],
      },
      'bit_rate': [
        {
          'gear_name': '1080P',
          'bit_rate': 2000,
          'play_addr': {
            'width': 1080,
            'height': 1920,
            'url_list': [
              'https://media.example/hd.mp4',
              'https://backup.example/hd.mp4',
            ],
          },
        },
        {
          'gear_name': '720P',
          'bit_rate': 1000,
          'play_addr': {
            'width': 720,
            'height': 1280,
            'url_list': [
              'https://media.example/sd.mp4',
              'http://127.0.0.1/no',
              'https://user:secret@media.example/no',
            ],
          },
        },
      ],
    },
  },
};
String routerPage(Map<String, Object> video) =>
    '<script>window._ROUTER_DATA = ${jsonEncode({
      'loaderData': {
        'video_(id)/page': {
          'videoInfoRes': {
            'item_list': [video],
          },
        },
      },
    })};</script>';
ResponseBody body(Object data, {int status = 200}) =>
    ResponseBody.fromString(data is String ? data : jsonEncode(data), status);
ResponseBody redirect(String url, {int status = 302}) =>
    ResponseBody.fromString(
      '',
      status,
      headers: {
        'location': [url],
      },
    );

class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.respond);
  final FutureOr<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];
  bool closed = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) => closed = true;
}
