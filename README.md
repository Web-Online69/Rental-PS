# Catatan Rental PS Online

Aplikasi mobile-first untuk dua admin. Data sesi, tarif, penjualan jajanan, dan status listrik disimpan di Supabase baru `catatan-rental-ps-online`, terpisah dari database lain, dan disinkronkan antar-perangkat. GitHub dipakai sebagai repositori kode.

## Isi proyek

- `index.html`, `styles.css`, `app.js`: aplikasi web statis.
- `config.js`: URL dan publishable key Supabase. Tidak berisi service key.
- `supabase/schema.sql`: skema, seed enam unit PS, RLS, transaksi, dan sinkronisasi Realtime. Skema ini juga mencakup hardening keamanan.

## Menyiapkan dua akun admin

1. Di Supabase Authentication, buat akun email untuk kedua admin.
2. Jalankan di SQL Editor, ganti alamat dengan email kedua admin:

```sql
insert into public.ps_admins(email, role) values
  ('email-pemilik@example.com', 'owner'),
  ('email-admin-kedua@example.com', 'admin')
on conflict (email) do update set role=excluded.role;
```

3. Masuk dari aplikasi dengan email dan kata sandi masing-masing. Jangan taruh kata sandi di repo.

## Cara kerja listrik padam

Tombol **Mati lampu** menjeda sisa waktu semua sesi aktif. Saat **Listrik menyala**, hitungan berlanjut. Tarif paket dan penjualan jajanan tidak berubah akibat jeda.

## Database

Supabase project ref: `tyujewmxyezswzxygymx` (Free, estimasi `$0/bulan`). Database lain tidak diubah.
