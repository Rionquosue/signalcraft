<?php

namespace Grav\Plugin\Storesync {
    function gmdate(string $format, ?int $stamp = null): string
    {
        return \gmdate($format, $stamp ?? $GLOBALS['fixture_clock']);
    }

    function strtotime(string $expression): int
    {
        return \strtotime($expression, $GLOBALS['fixture_clock']);
    }

    function usleep(int $microseconds): void
    {
        // The fake provider has no network and needs no real-world pacing.
    }
}

namespace Grav\Common\HTTP {
    use Symfony\Component\HttpClient\MockHttpClient;
    use Symfony\Component\HttpClient\Response\MockResponse;

    final class Client
    {
        public static function getClient(): MockHttpClient
        {
            return new MockHttpClient(function (string $method, string $url): MockResponse {
                if ($method !== 'GET') throw new \RuntimeException('Unexpected non-read request');
                $uri = parse_url($url);
                parse_str($uri['query'] ?? '', $query);
                $path = $uri['path'];
                $clock = \gmdate('Y-m-d', $GLOBALS['fixture_clock']);
                $key = $uri['host'] . $path;
                if (str_starts_with($path, '/v1/orders/')) $key = 'jinxxy_order_details';
                else $key = match ($path) {
                    '/v1/products' => 'jinxxy_product_list', '/v1/products/fixture' => 'jinxxy_product_details',
                    '/v1/orders' => 'jinxxy_order_pages', '/profile/games' => 'itch_game_list',
                    '/v2/products' => 'gumroad_product_list', '/v2/sales' => 'gumroad_sales_pages',
                    default => throw new \RuntimeException('Unmocked endpoint: ' . $key),
                };
                $GLOBALS['requests'][$key] = ($GLOBALS['requests'][$key] ?? 0) + 1;
                $page = (int) ($query['page'] ?? 1);
                $itch = array_sum(array_column(array_filter($GLOBALS['days'], fn ($day) => $day['day'] <= $clock), 'itch'));
                $orders = array_values(array_filter($GLOBALS['jinxxy'], fn ($order) => $order['paid_at'] <= $clock));
                $payload = match ($key) {
                    'jinxxy_product_list' => ['results' => [['id' => 'fixture']], 'page_count' => 1],
                    'jinxxy_product_details' => ['id' => 'fixture', 'base_price' => 15, 'currency_code' => 'USD'],
                    'jinxxy_order_pages' => ['results' => array_slice($orders, 100 * ($page - 1), 100), 'page_count' => (int) ceil(count($orders) / 100)],
                    'jinxxy_order_details' => ['order_items' => [['target_id' => 'fixture', 'target_type' => 'DIGITAL_PRODUCT']]],
                    'itch_game_list' => ['games' => [['id' => 401, 'min_price' => 900, 'purchases_count' => $itch]]],
                    'gumroad_product_list' => ['success' => true, 'products' => [
                        ['id' => 'starter', 'price' => 1400, 'currency' => 'usd', 'sales_count' => self::productSales('starter', $clock)],
                        ['id' => 'pro', 'price' => 3000, 'currency' => 'usd', 'sales_count' => self::productSales('pro', $clock)],
                    ]],
                    'gumroad_sales_pages' => self::sales($query, $clock),
                };

                return new MockResponse(json_encode($payload), ['response_headers' => ['content-type: application/json']]);
            });
        }

        private static function productSales(string $product, string $day): int
        {
            return count(array_filter($GLOBALS['gumroad'], fn ($sale) => $sale['product_id'] === $product && $sale['day'] <= $day));
        }

        private static function sales(array $query, string $clock): array
        {
            if (!isset($query['after'])) throw new \RuntimeException('Expected a rolling sale window');
            $rows = array_values(array_filter($GLOBALS['gumroad'], fn ($sale) => $sale['day'] >= $query['after'] && $sale['day'] <= $clock));
            $offset = (int) ($query['page_key'] ?? 0);
            // Small pages exercise cursor progression with a bounded mock.
            $size = 17;
            $sales = array_map(function ($sale) use ($clock) {
                $sale['refunded'] = isset($sale['refund_day']) && $sale['refund_day'] <= $clock;
                unset($sale['day'], $sale['refund_day']);
                return $sale;
            }, array_slice($rows, $offset, $size));
            $result = ['success' => true, 'sales' => $sales];
            if ($offset + $size < count($rows)) $result['next_page_key'] = (string) ($offset + $size);
            return $result;
        }
    }
}

namespace {
    use Grav\Plugin\Storesync\ReferralAnalytics;
    use Grav\Plugin\Storesync\StoreSync;

    chdir('/var/www/html');
    require 'vendor/autoload.php';
    require 'user/plugins/storesync/classes/ReferralAnalytics.php';
    require 'user/plugins/storesync/classes/StoreSync.php';

    $grav = \Grav\Common\Grav::instance();
    $scratch = sys_get_temp_dir() . '/storesync-sales-fixture-' . bin2hex(random_bytes(8));
    $grav['config'] = new class {
        public function get($key, $default = null) { return $key === 'plugins.storesync.gumroad_access_token' ? 'mock' : $default; }
    };
    $grav['locator'] = new class ($scratch) {
        public function __construct(private string $path) {}
        public function findResource($uri, $absolute, $directories) { return $this->path; }
    };
    $analytics = new ReferralAnalytics($grav);
    $sync = new StoreSync($grav);
    (new ReflectionMethod($analytics, 'database'))->invoke($analytics)->exec('PRAGMA synchronous = OFF');
    $cache = [];
    $GLOBALS['requests'] = $GLOBALS['days'] = $GLOBALS['jinxxy'] = $GLOBALS['gumroad'] = [];
    $start = strtotime('2026-12-06T12:00:00Z') - 89 * 86400;
    $revenue = $views = $clicks = $trackable = $matched = $converted = $jinxxyTotal = $itchTotal = 0;
    $referrals = ['newsletter', 'bluesky', 'direct'];
    $import = fn ($name) => new ReflectionMethod($sync, $name);
    try {
        for ($day = 0; $day < 90; $day++) {
            $GLOBALS['fixture_clock'] = $start + $day * 86400;
            $date = gmdate('Y-m-d', $GLOBALS['fixture_clock']);
            $itch = 1 + $day % 3;
            $dailyJinxxy = 1 + $day % 4;
            $GLOBALS['days'][] = ['day' => $date, 'itch' => $itch];
            $itchTotal += $itch;
            $jinxxyTotal += $dailyJinxxy;
            for ($j = 0; $j < $dailyJinxxy; $j++) $GLOBALS['jinxxy'][] = ['id' => "jinxxy-{$day}-{$j}", 'paid_at' => $date];
            foreach ($referrals as $index => $referral) {
                for ($i = 0; $i < 8 + $index * 4; $i++) {
                    if (!$analytics->record(['type' => 'view', 'referral' => $referral])) throw new RuntimeException('View fixture rejected');
                    $views++;
                }
                foreach (['starter.demo.gumroad.com/l/starter', 'studio.demo.gumroad.com/l/pro',
                            'jinxxy.com/store/example', 'example.itch.io/demo'] as $link => $destination) {
                    $id = substr(hash('sha256', "click:{$day}:{$referral}:{$link}"), 0, 32);
                    if (!$analytics->record(['type' => 'click', 'referral' => $referral, 'destination' => $destination, 'id' => $id])) {
                        throw new RuntimeException('Click fixture rejected');
                    }
                    $clicks++;
                    if ($link > 1) continue;
                    $trackable++;
                    if (($day + $link) % ($index + $link + 2) !== 0) continue;
                    $price = $link === 0 ? 1400 : 3000;
                    $product = $link === 0 ? 'starter' : 'pro';
                    $sale = ['id' => "gumroad-{$day}-{$index}-{$link}", 'day' => $date, 'paid' => true,
                             'price' => $price, 'currency' => 'usd', 'product_id' => $product,
                             'url_params' => ['storesync_click' => $id]];
                    $refunded = $day % 13 === 0 && $day < 87 && $index === 0;
                    if ($refunded) $sale['refund_day'] = gmdate('Y-m-d', $GLOBALS['fixture_clock'] + 86400);
                    else { $matched++; $converted++; $revenue += $price; }
                    $GLOBALS['gumroad'][] = $sale;
                    if ($day % 11 === 0 && !$refunded) {
                        $sale['id'] .= '-repeat';
                        $GLOBALS['gumroad'][] = $sale;
                        $matched++;
                        $revenue += $price;
                    }
                }
            }
            if ($day % 7 === 6 || $day === 89) {
                $import('syncGumroadReferrals')->invoke($sync, 'mock', $analytics);
            }
        }
        $GLOBALS['jinxxy'] = array_reverse($GLOBALS['jinxxy']);
        $import('syncJinxxy')->invokeArgs($sync, ['mock', &$cache]);
        $import('syncItch')->invokeArgs($sync, ['mock', &$cache]);
        $import('syncGumroad')->invokeArgs($sync, ['mock', &$cache]);
        $import('syncGumroadReferrals')->invoke($sync, 'mock', $analytics);
        $report = $analytics->report(90);
        $totals = [
            'page_views' => array_sum(array_column($report['views'], 'page_views')),
            'outbound_clicks' => array_sum(array_column($report['links'], 'clicks')),
            'trackable_gumroad_clicks' => array_sum(array_column($report['links'], 'trackable_clicks')),
            'converted_clicks' => array_sum(array_column($report['links'], 'converted_clicks')),
            'matched_gumroad_sales' => array_sum(array_column($report['sales'], 'sales')),
            'gross_usd_minor' => array_sum(array_column($report['sales'], 'gross_minor')),
            'jinxxy_sales_from_mock' => $cache['jinxxy']['sales']['fixture'],
            'itch_sales_from_mock' => $cache['itch']['products']['401']['sales'],
        ];
        if (array_values($totals) !== [$views, $clicks, $trackable, $converted, $matched, $revenue, $jinxxyTotal, $itchTotal]) {
            throw new RuntimeException('Unexpected simulation totals: ' . json_encode($totals));
        }
        if (count(array_unique(array_column($report['views'], 'day'))) !== 90) throw new RuntimeException('Unexpected day coverage');
        $totals['gumroad_conversion_percent'] = round(100 * $converted / $trackable, 2);
        $totals['gumroad_product_sales_from_mock'] = array_sum(array_column($cache['gumroad']['products'], 'sales'));
        $report['gumroad_configured'] = true; // Fixture connection, never a real provider token.
        $result = ['source' => 'simulation: local provider-shaped responses only', 'totals' => $totals,
                   'mock_request_counts' => $GLOBALS['requests'], 'daily_report' => $report];
        echo json_encode($result, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR), PHP_EOL;
    } finally {
        $file = $scratch . '/storesync-analytics/analytics.sqlite';
        if (is_file($file)) unlink($file);
        if (is_dir(dirname($file))) rmdir(dirname($file));
        if (is_dir($scratch)) rmdir($scratch);
    }
}
