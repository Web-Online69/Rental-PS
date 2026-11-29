# Catatan Rental PS Online

Aplikasi mobile-first tanpa login untuk pemakaian pribadi. Data sesi, tarif, penjualan jajanan, dan status listrik disimpan di Supabase baru `catatan-rental-ps-online`, terpisah dari database lain, dan disinkronkan antar-perangkat. Siapa pun yang memiliki URL dapat membaca dan mengubah data. GitHub dipakai sebagai repositori kode.

Aplikasi dapat dipasang di layar utama HP sebagai PWA. PWA menyimpan shell aplikasi agar terbuka kembali, tetapi pencatatan dan sinkronisasi tetap membutuhkan internet.

## Isi proyek

- `index.html`, `styles.css`, `app.js`: aplikasi web statis.
- `config.js`: URL dan publishable key Supabase. Tidak berisi service key.
- `manifest.webmanifest`, `service-worker.js`, `icons/`: pengaturan PWA, cache shell, dan ikon Blessing Game.
- `supabase/schema.sql`: skema, seed enam unit PS, RLS, transaksi, dan sinkronisasi Realtime. `supabase/public_link_access.sql` membuka akses tanpa login.

## Akses

Mode tautan publik dipilih untuk penggunaan pribadi tanpa login. Jangan sebarkan URL; siapa pun yang mendapatkannya bisa melihat dan mengubah seluruh catatan Rental PS.

## Cara kerja listrik padam

Tombol **Mati lampu** menjeda sisa waktu semua sesi aktif. Saat **Listrik menyala**, hitungan berlanjut. Tarif paket dan penjualan jajanan tidak berubah akibat jeda.

## Database

Supabase project ref: `tyujewmxyezswzxygymx` (Free, estimasi `$0/bulan`). Database lain tidak diubah.
