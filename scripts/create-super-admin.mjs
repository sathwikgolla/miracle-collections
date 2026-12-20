/**
 * Set SUPER_ADMIN_EMAIL to a verified, trusted administrator mailbox.
 * Run with: node --env-file=.env.local scripts/create-super-admin.mjs
 * For an existing account, explicitly pass --repair to restore the admin profile.
 * Existing authentication credentials are never changed.
 */
import { createClient } from '@supabase/supabase-js';
import { randomBytes } from 'node:crypto';

const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
const email = process.env.SUPER_ADMIN_EMAIL?.trim();
if (!email) {
  console.error('Set SUPER_ADMIN_EMAIL to the verified administrator mailbox.');
  process.exit(1);
}
const name = 'Super Admin';

if (!url || !serviceKey) {
  console.error(
    'Missing NEXT_PUBLIC_SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY. Run with `node --env-file=.env.local`.'
  );
  process.exit(1);
}

async function provisionAdmin() {
  const admin = createClient(url, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  const repair = process.argv.includes('--repair');
  let userId;

  if (!repair) {
    // Bootstrap only. The owner sets their password via the existing recovery flow.
    const { data, error } = await admin.auth.admin.createUser({
      email,
      password: randomBytes(32).toString('base64url') + 'aA1!',
      email_confirm: true,
      user_metadata: { name },
    });
    if (error || !data.user) {
      console.error('Account creation failed. Verify the account before attempting profile repair.');
      process.exit(1);
    }
    userId = data.user.id;
  } else {
    const { data: list, error: listErr } = await admin.auth.admin.listUsers({
      page: 1,
      perPage: 1000,
    });
    if (listErr) {
      console.error('Could not look up existing users.');
      process.exit(1);
    }
    const existing = list.users.find(
      (u) => (u.email || '').toLowerCase() === email.toLowerCase()
    );
    if (!existing) {
      console.error('Failed to create user.');
      process.exit(1);
    }
    if (!existing.email_confirmed_at) {
      console.error('Cannot repair an unverified account.');
      process.exit(1);
    }
    userId = existing.id;
  }

  // The DB trigger creates a 'customer' profile on signup; elevate it to admin.
  // The service-role client bypasses RLS, and only this account gets this role.
  const { error: profileErr } = await admin
    .from('profiles')
    .upsert({ id: userId, name, email, role: 'admin', status: 'active' }, { onConflict: 'id' });

  if (profileErr) {
    console.error('Failed to set admin profile.');
    process.exit(1);
  }

  console.log(!repair
    ? 'Administrator created. Use /forgot-password to set the login password.'
    : 'Administrator profile repaired. Credentials unchanged.');
}

provisionAdmin().catch(() => {
  console.error('Unexpected administrator provisioning error.');
  process.exit(1);
});
