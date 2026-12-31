import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';

/// 礼物与钱包(阶段 6c):目录、余额、充值(演示)、发送礼物。
class GiftRepository {
  GiftRepository(this._client);

  final ApiClient _client;

  /// 礼物目录(按 sort_order 升序)。
  Future<List<Gift>> catalog() async {
    final response = await _client.dio.get('/gifts');
    final data = response.data['data'] as List<dynamic>? ?? [];
    return data.map((e) => Gift.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// 当前用户金币余额。
  Future<int> wallet() async {
    final response = await _client.dio.get('/wallet');
    return (response.data['data']['balance'] as num).toInt();
  }

  /// 充值(演示接口;生产接支付渠道)。返回充值后余额。
  Future<int> recharge(int amount) async {
    final response = await _client.dio.post(
      '/wallet/recharge',
      data: {'amount': amount},
    );
    return (response.data['data']['balance'] as num).toInt();
  }

  /// 发送礼物:服务端扣余额 + 写记录 + 礼物弹幕广播。返回弹幕与新余额。
  Future<SendGiftResult> send(String liveId, String giftId, {int count = 1}) async {
    final response = await _client.dio.post(
      '/live/$liveId/gifts',
      data: {'giftId': giftId, 'count': count},
    );
    final data = response.data['data'] as Map<String, dynamic>;
    return SendGiftResult(
      message: LiveChatMessage.fromJson(data['message'] as Map<String, dynamic>),
      balance: (data['balance'] as num).toInt(),
    );
  }
}

final giftRepositoryProvider = Provider<GiftRepository>(
  (ref) => GiftRepository(ApiClient.instance),
);