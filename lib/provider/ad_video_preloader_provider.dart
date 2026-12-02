import 'package:flutter_ad_ecommerce/provider/account_provider.dart';
import 'package:flutter_ad_ecommerce/service/ad_video_preloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final adVideoPreloaderProvider = Provider<AdVideoPreloader>((ref) {
  final preloader = AdVideoPreloader();
  ref.listen(accountNotifierProvider.select((account) => account.id), (
    old,
    next,
  ) {
    if (old != next) preloader.clear();
  });
  ref.onDispose(preloader.dispose);
  return preloader;
});
