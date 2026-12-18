/**
 * Update Admin Email Script
 * 
 * This script updates the admin user's email in Supabase Auth and the profiles table.
 * Set NEW_ADMIN_EMAIL and run with: node --env-file=.env.local scripts/update-admin-email.ts
 * 
 * Prerequisites:
 * - Set NEXT_PUBLIC_SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in .env
 * - The admin user must already exist in auth.users
 */

import { createClient } from '@supabase/supabase-js';

const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;

if (!supabaseUrl || !serviceRoleKey) {
  console.error('Missing NEXT_PUBLIC_SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY environment variables');
  process.exit(1);
}

const supabase = createClient(supabaseUrl, serviceRoleKey, {
  auth: {
    autoRefreshToken: false,
    persistSession: false
  }
});

async function updateAdminEmail() {
  const newEmail = process.env.NEW_ADMIN_EMAIL?.trim();
  if (!newEmail) {
    console.error('Set NEW_ADMIN_EMAIL to the verified destination mailbox.');
    process.exit(1);
  }

  try {
    console.log('Fetching admin user from profiles table...');
    const { data: adminProfile, error: profileError } = await supabase
      .from('profiles')
      .select('*')
      .eq('role', 'admin')
      .single();

    if (profileError) {
      console.error('Error fetching admin profile.');
      process.exit(1);
    }

    if (!adminProfile) {
      console.error('No admin user found in profiles table');
      process.exit(1);
    }

    // Update email in auth.users using Admin API
    const { error: authError } = await supabase.auth.admin.updateUserById(
      adminProfile.id,
      { email: newEmail }
    );

    if (authError) {
      console.error('Error updating email in auth.users.');
      console.error('Note: You may need to manually update this in the Supabase Dashboard');
      console.error('Go to: Authentication → Users → Find admin user → Edit → Update email');
      process.exit(1);
    }

    // Update email in profiles table
    const { error: updateError } = await supabase
      .from('profiles')
      .update({ 
        email: newEmail,
        updated_at: new Date().toISOString()
      })
      .eq('id', adminProfile.id);

    if (updateError) {
      console.error('Error updating email in profiles table.');
      process.exit(1);
    }

    console.log('✓ Successfully updated email in profiles table');
    console.log('\nAdmin email update complete!');
    console.log('\nNote: The user will need to reset their password to log in with the new email.');

  } catch {
    console.error('Unexpected error.');
    process.exit(1);
  }
}

updateAdminEmail();
