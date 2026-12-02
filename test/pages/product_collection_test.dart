import 'package:flutter_ad_ecommerce/constants/colors.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_ad_ecommerce/models/product.dart';
import 'package:flutter_ad_ecommerce/pages/single_product_details.dart';
import 'package:flutter_ad_ecommerce/provider/collection_provider.dart';
import 'package:flutter_ad_ecommerce/provider/dio_provider.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/selection_option_tile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _CollectionApi {
  _CollectionApi({this.saved = false, this.status = 'active'});

  bool saved;
  final String? status;
  String? deletedAt;
  bool hideSavedProduct = false;
  bool rejectCartAddition = false;
  bool failLookup = false;
  bool failMutation = false;
  bool collectionMissing = false;
  bool secondPage = false;
  List<Map<String, dynamic>> variants = [];
  Map<String, dynamic> refundPolicy = {};
  final requests = <RequestOptions>[];
  Object? navigationResult;

  Map<String, dynamic> get product => {
    'id': 'product',
    'name': 'Test product',
    'price': 100,
    'isCollected': saved,
    'variants': variants,
    ...refundPolicy,
    'deletedAt': deletedAt,
    if (status != null) 'status': status,
  };

  Dio createDio() {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          Object response;
          if (options.path == '/api/product/product') {
            response = {'success': !failLookup, 'data': product};
          } else if (options.path == '/api/collection/list') {
            final page = options.queryParameters['page'];
            response = {
              'success': !failLookup,
              'data': {
                'collections': [
                  if (secondPage && page == 1)
                    {'productId': 'different-product'},
                  if (saved && !hideSavedProduct && (!secondPage || page == 2))
                    {'productId': 'product'},
                ],
                'totalPages': secondPage ? 2 : 1,
              },
            };
          } else if (options.path == 'api/cart/list') {
            response = {'success': true, 'data': []};
          } else if (options.path == '/api/cart/item' && rejectCartAddition) {
            handler.reject(
              DioException.badResponse(
                statusCode: 400,
                requestOptions: options,
                response: Response(
                  requestOptions: options,
                  statusCode: 400,
                  data: {'message': 'Product variant is inactive'},
                ),
              ),
            );
            return;
          } else if (options.path == '/api/cart/item') {
            response = {'success': true};
          } else if (options.path == '/api/collection') {
            if (options.method == 'DELETE' && collectionMissing) {
              saved = false;
              handler.reject(
                DioException.badResponse(
                  statusCode: 404,
                  requestOptions: options,
                  response: Response(
                    requestOptions: options,
                    statusCode: 404,
                    data: {
                      'success': false,
                      'statusCode': 404,
                      'message': 'Collection not found',
                    },
                  ),
                ),
              );
              return;
            }
            if (!failMutation) saved = options.method == 'POST';
            response = {'success': !failMutation};
          } else {
            throw StateError('Unexpected request: ${options.path}');
          }
          handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: response),
          );
        },
      ),
    );
    return dio;
  }
}

Future<void> _openProduct(
  WidgetTester tester,
  _CollectionApi api, {
  String source = 'cart',
  bool hideCollection = false,
  bool omitCollectionStatus = false,
  String? productVariantId,
}) async {
  final dio = api.createDio();
  addTearDown(() => dio.close());
  final product = api.product;
  if (omitCollectionStatus) product.remove('isCollected');
  final extra = <String, dynamic>{
    if (productVariantId != null) 'productVariantId': productVariantId,
    if (source == 'order')
      'productId': 'product'
    else
      'product': Product.fromApiResponseMap(product),
    if (source == 'collection')
      'removeFromCollection': true
    else
      'hideAddCartItemButton': true,
    if (hideCollection) 'hideAddCollectionButton': true,
  };
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => Scaffold(
          body: TextButton(
            onPressed: () async {
              api.navigationResult = await context.push(
                '/details',
                extra: extra,
              );
            },
            child: const Text('Open product'),
          ),
        ),
      ),
      GoRoute(
        path: '/details',
        builder: (context, state) => SingleProductDetails(extra: state.extra),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dioProvider.overrideWithValue(dio)],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.tap(find.text('Open product'));
  await tester.pumpAndSettle();
}

Future<void> _tapAction(WidgetTester tester, String label) async {
  final action = find.widgetWithText(ElevatedButton, label);
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
}

void main() {
  for (final policy in <(Map<String, dynamic>, String?)>[
    ({'refundWindowHours': 0}, '無鑑賞期'),
    ({'refundWindowHours': 1}, '1小時鑑賞期'),
    ({'refundWindowHours': 12}, '12小時鑑賞期'),
    ({'refundWindowHours': 24}, '1日鑑賞期'),
    ({'refundWindowHours': 36}, '36小時鑑賞期'),
    ({'refundWindowHours': 72}, '3日鑑賞期'),
    ({'refundWindowHours': 73}, '3日鑑賞期'),
    ({'refundWindowHours': 95}, '3日鑑賞期'),
    ({'refundWindowHours': 168}, '7日鑑賞期'),
    ({'refundWindowHours': 192}, '8日鑑賞期'),
    ({'refundWindowHours': 720}, '30日鑑賞期'),
    ({'refundWindowHours': null}, null),
    ({}, null),
  ]) {
    testWidgets('unnamed variant refund badge respects hours ${policy.$1}', (
      tester,
    ) async {
      final api = _CollectionApi()
        ..refundPolicy = {'refundWindowDays': 99}
        ..variants = [
          {'id': 'default', ...policy.$1},
        ];
      await _openProduct(tester, api);
      final label = policy.$2;
      if (label == null) {
        expect(find.textContaining('鑑賞期'), findsNothing);
      } else {
        expect(find.text(label), findsOneWidget);
        final chips = tester.widget<Wrap>(
          find
              .ancestor(of: find.text(label), matching: find.byType(Wrap))
              .first,
        );
        final texts = chips.children.map(
          (chip) => ((chip as Container).child as Text).data,
        );
        expect(texts, ['狀態：上架中', '庫存：0', label]);
      }
      expect(find.text('99日鑑賞期'), findsNothing);
      final copied = Product.fromApiResponseMap(
        api.product,
      ).copyWith(isCollected: true);
      final variant = copied.variants.single.copyWith(price: 10);
      expect(
        variant.toMap().containsKey('refundWindowHours'),
        policy.$1.containsKey('refundWindowHours'),
      );
      expect(variant.refundWindowHours, policy.$1['refundWindowHours']);
      expect(copied.toMap().containsKey('refundWindowDays'), isFalse);
    });
  }

  testWidgets(
    'switching selected variants recomputes the policy without inheritance',
    (tester) async {
      final api = _CollectionApi()
        ..refundPolicy = {'refundWindowDays': 99}
        ..variants = [
          {
            'id': 'trial',
            'name': '體驗班',
            'availableStock': 3,
            'refundWindowHours': 0,
          },
          {
            'id': 'advanced',
            'name': '進階班',
            'availableStock': 3,
            'refundWindowHours': 36,
          },
          {
            'id': 'full',
            'name': '完整課程',
            'availableStock': 3,
            'refundWindowHours': null,
          },
          {'id': 'unknown', 'name': '待確認', 'availableStock': 3},
        ];
      await _openProduct(tester, api, source: 'collection');
      expect(find.text('依所選規格'), findsNothing);
      expect(find.textContaining('鑑賞期'), findsNothing);
      for (final selection in [
        ('體驗班', '無鑑賞期'),
        ('進階班', '36小時鑑賞期'),
        ('完整課程', null),
        ('待確認', null),
      ]) {
        await tester.ensureVisible(find.text(selection.$1));
        await tester.tap(find.text(selection.$1));
        await tester.pumpAndSettle();
        expect(find.text('依所選規格'), findsNothing);
        if (selection.$2 == null) {
          expect(find.textContaining('鑑賞期'), findsNothing);
        } else {
          expect(find.text(selection.$2!), findsOneWidget);
        }
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final policies in <(List<Map<String, dynamic>>, String?)>[
    (
      [
        {'refundWindowHours': 192},
        {'refundWindowHours': 192},
      ],
      '8日鑑賞期',
    ),
    (
      [
        {'refundWindowHours': 0},
        {'refundWindowHours': 0},
      ],
      '無鑑賞期',
    ),
    (
      [
        {'refundWindowHours': null},
        {'refundWindowHours': null},
      ],
      null,
    ),
    (
      [
        {'refundWindowHours': 192},
        {'refundWindowHours': 720},
      ],
      null,
    ),
    (
      [
        {'refundWindowHours': 192},
        {'refundWindowHours': null},
      ],
      null,
    ),
    (
      [
        {'refundWindowHours': 192},
        {},
      ],
      null,
    ),
  ]) {
    testWidgets(
      'unselected variants show only a known common policy ${policies.$1}',
      (tester) async {
        final api = _CollectionApi()
          ..variants = [
            for (var i = 0; i < policies.$1.length; i++)
              {
                'id': 'variant-$i',
                'name': '規格$i',
                'availableStock': 3,
                ...policies.$1[i],
              },
          ];
        await _openProduct(tester, api, source: 'collection');
        final options = tester.widgetList<SelectionOptionTile>(
          find.byType(SelectionOptionTile),
        );
        expect(options, hasLength(2));
        expect(options.every((option) => !option.isSelected), isTrue);
        expect(find.text('依所選規格'), findsNothing);
        if (policies.$2 == null) {
          expect(find.textContaining('鑑賞期'), findsNothing);
        } else {
          expect(find.text(policies.$2!), findsOneWidget);
        }
      },
    );
  }

  testWidgets(
    'cart detail preserves the selected row policy even if now sold out',
    (tester) async {
      final api = _CollectionApi()
        ..variants = [
          {
            'id': 'trial',
            'name': '體驗班',
            'availableStock': 2,
            'refundWindowHours': 0,
          },
          {
            'id': 'advanced',
            'name': '進階班',
            'availableStock': 0,
            'refundWindowHours': 192,
          },
        ];
      await _openProduct(tester, api, productVariantId: 'advanced');
      expect(find.text('8日鑑賞期'), findsOneWidget);
      expect(find.text('無鑑賞期'), findsNothing);
      expect(find.text('依所選規格'), findsNothing);
      expect(find.text('庫存：0'), findsOneWidget);
    },
  );

  testWidgets(
    'named variants stay visible and cart uses the selected in-stock variant',
    (tester) async {
      final api = _CollectionApi()
        ..variants = [
          {
            'id': 'sold-out',
            'name': 'ＴＥＳＴ',
            'status': 'active',
            'price': 500,
            'availableStock': 0,
          },
          {
            'id': 'in-stock',
            'name': 'ＷＡＥ',
            'status': 'active',
            'price': 299,
            'availableStock': 2,
          },
        ];
      await _openProduct(tester, api, source: 'collection');
      expect(find.text('選擇規格'), findsOneWidget);
      final options = tester
          .widgetList<SelectionOptionTile>(find.byType(SelectionOptionTile))
          .toList();
      expect(options.length, 2);
      expect(options.first.onTap, isNull);
      expect(options.first.secondaryText, '已售完');
      expect(options.last.isSelected, isTrue);
      expect(find.text('庫存：2'), findsOneWidget);
      await tester.ensureVisible(find.text('ＴＥＳＴ'));
      await tester.tap(find.text('ＴＥＳＴ'));
      await tester.pump();
      await _tapAction(tester, '加入購物車');
      expect(
        api.requests
            .where((r) => r.path == '/api/cart/item')
            .single
            .data['productVariantId'],
        'in-stock',
      );
    },
  );

  for (final source in ['cart', 'collection']) {
    testWidgets('one named variant stays visible from $source', (tester) async {
      final api = _CollectionApi()
        ..variants = [
          {
            'id': 'only',
            'name': '12個月',
            'status': 'active',
            'availableStock': 2,
          },
        ];
      await _openProduct(tester, api, source: source);
      expect(find.text('12個月'), findsOneWidget);
      expect(find.text(source == 'cart' ? '商品規格' : '選擇規格'), findsOneWidget);
    });
  }

  for (final defaultStock in [null, 0, 2]) {
    testWidgets(
      'no variants or a single unnamed default hides the list: $defaultStock',
      (tester) async {
        final api = _CollectionApi()
          ..variants = [
            if (defaultStock != null)
              {
                'id': 'default',
                'name': null,
                'status': 'active',
                'availableStock': defaultStock,
              },
          ];
        await _openProduct(tester, api, source: 'collection');
        expect(find.text('選擇規格'), findsNothing);
        expect(find.text('商品規格'), findsNothing);
        expect(find.byType(SelectionOptionTile), findsNothing);
        if (defaultStock == 2) {
          await _tapAction(tester, '加入購物車');
          expect(
            api.requests
                .where((r) => r.path == '/api/cart/item')
                .single
                .data['productVariantId'],
            'default',
          );
        }
      },
    );
  }

  testWidgets(
    'all sold-out named variants remain visible and cannot be added',
    (tester) async {
      final api = _CollectionApi()
        ..variants = [
          {'id': 'a', 'name': 'A', 'status': 'active', 'availableStock': 0},
          {'id': 'b', 'name': 'B', 'status': 'active', 'availableStock': 0},
          {
            'id': 'historical',
            'name': 'Historical',
            'status': 'inactive',
            'availableStock': 5,
          },
        ];
      await _openProduct(tester, api, source: 'collection');
      final options = tester
          .widgetList<SelectionOptionTile>(find.byType(SelectionOptionTile))
          .toList();
      expect(options.length, 2);
      expect(
        options.every((option) => option.onTap == null && !option.isSelected),
        isTrue,
      );
      expect(find.text('Historical'), findsNothing);
      expect(
        tester
            .widget<ElevatedButton>(
              find.widgetWithText(ElevatedButton, '加入購物車'),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'Soft-deleted active product is read-only and cannot be purchased',
    (tester) async {
      final api = _CollectionApi(saved: true)
        ..deletedAt = '2026-09-17T00:00:00Z'
        ..variants = [
          {
            'id': 'variant',
            'name': 'Small',
            'status': 'active',
            'availableStock': 10,
          },
        ];
      await _openProduct(tester, api, source: 'collection');
      expect(find.text('加入購物車'), findsNothing);
      expect(find.text('選擇規格'), findsNothing);
      expect(find.text('商品規格'), findsOneWidget);
      final product = Product.fromApiResponseMap(api.product);
      expect(product.copyWith(name: 'Renamed').isPurchasable, isFalse);
      expect(product.toMap()['deletedAt'], isNotNull);
    },
  );

  testWidgets(
    'Hidden inactive collection stays saved without an automatic DELETE',
    (tester) async {
      final api = _CollectionApi(saved: true, status: 'inactive')
        ..hideSavedProduct = true;
      await _openProduct(tester, api);
      expect(find.text('加入收藏'), findsNothing);
      expect(api.saved, isTrue);
      expect(api.requests.where((r) => r.method == 'DELETE'), isEmpty);
    },
  );

  testWidgets(
    'Unavailable cart addition refreshes product and requires choosing a remaining variant',
    (tester) async {
      final api = _CollectionApi(saved: true)
        ..rejectCartAddition = true
        ..variants = [
          {
            'id': 'old',
            'name': 'Small',
            'status': 'active',
            'availableStock': 10,
          },
        ];
      await _openProduct(tester, api, source: 'collection');
      api.variants = [
        {'id': 'new', 'name': 'Large', 'status': 'active', 'availableStock': 5},
      ];
      await _tapAction(tester, '加入購物車');
      expect(find.text('選擇規格'), findsOneWidget);
      final option = tester.widget<SelectionOptionTile>(
        find.byType(SelectionOptionTile),
      );
      expect(option.isSelected, isFalse);
      expect(
        api.requests.where((r) => r.path == '/api/product/product').length,
        1,
      );
      // Load the current cart before adding, then reconcile after the failure.
      expect(api.requests.where((r) => r.path == 'api/cart/list').length, 2);
      expect(
        api.requests
            .where((r) => r.path == '/api/cart/item')
            .single
            .data['productVariantId'],
        'old',
      );
    },
  );

  for (final source in ['cart', 'order', 'collection']) {
    for (final status in ['active', 'inactive', null]) {
      testWidgets('Saved $status product can be removed from $source', (
        tester,
      ) async {
        final api = _CollectionApi(saved: true, status: status);
        await _openProduct(tester, api, source: source);
        expect(find.text('移除收藏'), findsOneWidget);
        expect(find.text('加入收藏'), findsNothing);
        if (status != 'active') {
          expect(find.text('加入購物車'), findsNothing);
        }
        expect(
          api.requests.where((r) => r.path == '/api/product/product').length,
          source == 'order' ? 1 : 0,
        );
        if (source == 'collection') {
          expect(api.requests, isEmpty);
        }
        await _tapAction(tester, '移除收藏');
        expect(api.saved, isFalse);
        if (source == 'collection') {
          expect(find.text('Open product'), findsOneWidget);
          expect(api.navigationResult, {'reload': true});
        } else {
          expect(find.byType(SingleProductDetails), findsOneWidget);
          expect(
            find.text('加入收藏'),
            status == 'active' ? findsOneWidget : findsNothing,
          );
        }
      });
    }
  }

  testWidgets('Add switches to remove; a failed mutation keeps the action', (
    tester,
  ) async {
    final api = _CollectionApi()..failMutation = true;
    await _openProduct(tester, api);
    await _tapAction(tester, '加入收藏');
    expect(api.saved, isFalse);
    expect(find.text('加入收藏'), findsOneWidget);
    expect(
      tester.widget<SnackBar>(find.byType(SnackBar)).backgroundColor,
      AppColors.snackbarErrorColor,
    );
    api.failMutation = false;
    await _tapAction(tester, '加入收藏');
    expect(api.saved, isTrue);
    expect(find.text('移除收藏'), findsOneWidget);
    await _tapAction(tester, '移除收藏');
    expect(api.saved, isFalse);
    expect(find.text('加入收藏'), findsOneWidget);
  });

  for (final source in ['cart', 'collection']) {
    testWidgets(
      'Already removed collection clears the saved action from $source',
      (tester) async {
        final api = _CollectionApi(saved: true, status: 'inactive')
          ..collectionMissing = true;
        await _openProduct(tester, api, source: source);
        await _tapAction(tester, '移除收藏');
        expect(api.saved, isFalse);
        expect(api.requests.where((r) => r.method == 'DELETE').single.data, {
          'productId': 'product',
        });
        expect(api.requests.last.path, '/api/collection/list');
        if (source == 'collection') {
          expect(find.text('Open product'), findsOneWidget);
          expect(api.navigationResult, {'reload': true});
        } else {
          expect(find.byType(SingleProductDetails), findsOneWidget);
          expect(find.text('移除收藏'), findsNothing);
          expect(find.text('加入收藏'), findsNothing);
        }
      },
    );
  }

  testWidgets('Failed removal from collections stays open and can retry', (
    tester,
  ) async {
    final api = _CollectionApi(saved: true, status: 'inactive')
      ..failMutation = true;
    await _openProduct(tester, api, source: 'collection');
    await _tapAction(tester, '移除收藏');
    expect(api.saved, isTrue);
    expect(find.text('移除收藏'), findsOneWidget);
    expect(api.navigationResult, isNull);
    expect(
      tester.widget<SnackBar>(find.byType(SnackBar)).backgroundColor,
      AppColors.snackbarErrorColor,
    );
    api.failMutation = false;
    await _tapAction(tester, '移除收藏');
    expect(api.navigationResult, {'reload': true});
  });

  testWidgets('API collection status does not scan collection pages', (
    tester,
  ) async {
    final api = _CollectionApi(saved: true)..secondPage = true;
    await _openProduct(tester, api);
    expect(find.text('移除收藏'), findsOneWidget);
    final requests = api.requests.where(
      (r) => r.path == '/api/collection/list',
    );
    expect(requests, isEmpty);
    expect(api.requests, isEmpty);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SingleProductDetails)),
    );
    expect(container.read(collectionNotifierProvider).isInitial, isTrue);
  });

  testWidgets('Failed membership lookup offers retry rather than guessing', (
    tester,
  ) async {
    final api = _CollectionApi(saved: true)..failLookup = true;
    await _openProduct(tester, api, omitCollectionStatus: true);
    expect(find.text('加入收藏'), findsNothing);
    expect(find.text('移除收藏'), findsNothing);
    api.failLookup = false;
    await _tapAction(tester, '重試讀取收藏狀態');
    expect(find.text('移除收藏'), findsOneWidget);
  });

  testWidgets('Embedded product without status fetches product detail once', (
    tester,
  ) async {
    final api = _CollectionApi(saved: true);
    await _openProduct(tester, api, omitCollectionStatus: true);
    expect(find.text('移除收藏'), findsOneWidget);
    expect(api.requests.map((r) => r.path), ['/api/product/product']);
  });

  testWidgets('API false overrides the collection navigation hint', (
    tester,
  ) async {
    final api = _CollectionApi(saved: false);
    await _openProduct(tester, api, source: 'collection');
    expect(find.text('加入收藏'), findsOneWidget);
    expect(find.text('移除收藏'), findsNothing);
    expect(api.requests, isEmpty);
  });

  testWidgets('Inactive unsaved product cannot be added to collections', (
    tester,
  ) async {
    await _openProduct(tester, _CollectionApi(status: 'inactive'));
    expect(find.text('加入收藏'), findsNothing);
    expect(find.text('移除收藏'), findsNothing);
    expect(find.text('加入購物車'), findsNothing);
  });

  testWidgets('Explicit hide flag still suppresses the collection action', (
    tester,
  ) async {
    final api = _CollectionApi(saved: true);
    await _openProduct(tester, api, hideCollection: true);
    expect(find.text('加入收藏'), findsNothing);
    expect(find.text('移除收藏'), findsNothing);
    expect(api.requests, isEmpty);
  });

  testWidgets('Inactive product variants are displayed without selection', (
    tester,
  ) async {
    final api = _CollectionApi(saved: true, status: 'inactive')
      ..variants = [
        {'id': 'a', 'name': 'Small', 'status': 'active', 'availableStock': 10},
        {'id': 'b', 'name': 'Large', 'status': 'inactive', 'availableStock': 0},
      ];
    await _openProduct(tester, api, source: 'collection');
    expect(find.text('選擇規格'), findsNothing);
    expect(find.byType(SelectionOptionTile), findsNothing);
    expect(find.text('商品規格'), findsOneWidget);
    expect(find.text('Small'), findsOneWidget);
    expect(find.text('Large'), findsOneWidget);
    expect(find.text('加入購物車'), findsNothing);
  });
}
