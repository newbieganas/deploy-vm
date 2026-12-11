<?php
declare(strict_types=1);

/*
 * Generate config/config.php untuk VM2 dari environment variables.
 * Dipanggil oleh 40-config.sh; tidak membaca file secret sendiri.
 *
 * Contoh manual:
 *   TRAVEL_BASE_URL=https://10.10.1.11 \
 *   TRAVEL_DB_HOST=10.10.22.13 ... \
 *   php render-config.php /var/www/travel-app/config/config.php
 *
 * Nilai divalidasi minimal sebelum ditulis. Output memakai var_export agar
 * password dengan karakter kutip tetap aman.
 */

function env_required(string $key): string
{
    $value = getenv($key);
    if ($value === false || $value === '') {
        fwrite(STDERR, "RENDER_CONFIG_ENV_KOSONG: {$key}" . PHP_EOL);
        exit(1);
    }
    return $value;
}

function env_optional(string $key): string
{
    $value = getenv($key);
    return $value === false ? '' : $value;
}

$out = $argv[1] ?? '';
if ($out === '') {
    fwrite(STDERR, "RENDER_CONFIG_OUTPUT_WAJIB" . PHP_EOL);
    exit(1);
}

$port = env_required('TRAVEL_DB_PORT');
if (preg_match('/^[0-9]{1,5}$/', $port) !== 1 || (int) $port < 1 || (int) $port > 65535) {
    fwrite(STDERR, "RENDER_CONFIG_DB_PORT_TIDAK_VALID" . PHP_EOL);
    exit(1);
}

$baseUrl = env_required('TRAVEL_BASE_URL');
if (filter_var($baseUrl, FILTER_VALIDATE_URL) === false || !str_starts_with($baseUrl, 'https://')) {
    fwrite(STDERR, "RENDER_CONFIG_BASE_URL_HARUS_HTTPS" . PHP_EOL);
    exit(1);
}

$sslMode = env_required('TRAVEL_DB_SSLMODE');
if (!in_array($sslMode, ['require', 'verify-ca', 'verify-full'], true)) {
    fwrite(STDERR, "RENDER_CONFIG_SSLMODE_TIDAK_VALID" . PHP_EOL);
    exit(1);
}

$trusted = array_values(array_filter(array_map(
    'trim',
    explode(',', env_optional('TRAVEL_TRUSTED_PROXIES'))
), static fn (string $item): bool => $item !== ''));

$config = [
    'app' => [
        'name'     => 'Ces Mangkati',
        'env'      => 'production',
        'base_url' => $baseUrl,
        'version'  => '1.0.0',
    ],
    'db' => [
        'host'        => env_required('TRAVEL_DB_HOST'),
        'port'        => (int) $port,
        'name'        => env_required('TRAVEL_DB_NAME'),
        'sslmode'     => $sslMode,
        'sslrootcert' => env_required('TRAVEL_DB_SSLROOTCERT'),
        'roles'       => [
            'auth'  => ['user' => 'ag_auth',  'password' => env_required('TRAVEL_DB_AUTH_PASSWORD')],
            'sopir' => ['user' => 'ag_sopir', 'password' => env_required('TRAVEL_DB_SOPIR_PASSWORD')],
            'maint' => ['user' => 'ag_maint', 'password' => env_required('TRAVEL_DB_MAINT_PASSWORD')],
            'tiket' => ['user' => 'ag_tiket', 'password' => env_required('TRAVEL_DB_TIKET_PASSWORD')],
            'admin' => ['user' => 'ag_admin', 'password' => env_required('TRAVEL_DB_ADMIN_PASSWORD')],
            'super' => ['user' => 'ag_super', 'password' => env_required('TRAVEL_DB_SUPER_PASSWORD')],
        ],
    ],
    'session' => [
        'name'      => '__Host-travel_session',
        'save_path' => env_required('TRAVEL_SESSION_PATH'),
    ],
    'security' => [
        'app_secret'      => env_required('TRAVEL_APP_SECRET'),
        'dummy_hash'      => env_required('TRAVEL_DUMMY_HASH'),
        'trusted_proxies' => $trusted,
        'argon'           => [
            'memory_cost' => 65536,
            'time_cost'   => 3,
            'threads'     => 2,
        ],
    ],
    'log' => [
        'path' => env_required('TRAVEL_LOG_PATH'),
    ],
];

$code = "<?php\ndeclare(strict_types=1);\n\nreturn " . var_export($config, true) . ";\n";
if (file_put_contents($out, $code, LOCK_EX) === false) {
    fwrite(STDERR, "RENDER_CONFIG_GAGAL_MENULIS: {$out}" . PHP_EOL);
    exit(1);
}

chmod($out, 0640);
