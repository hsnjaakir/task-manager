<?php

namespace App\Console\Commands;

use App\Models\User;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Facades\Validator;

/**
 * Creates the first admin account, or promotes an existing user to admin.
 *
 *   php artisan app:create-admin                 (asks for name, email, password)
 *   php artisan app:create-admin you@example.com (promotes or creates that email)
 */
class CreateAdmin extends Command
{
    protected $signature = 'app:create-admin {email? : Email of the admin account}';

    protected $description = 'Create an admin user, or promote an existing user to admin';

    public function handle(): int
    {
        $email = $this->argument('email') ?: $this->ask('Admin email');

        if (Validator::make(['email' => $email], ['email' => 'required|email'])->fails()) {
            $this->error('That is not a valid email address.');
            return self::FAILURE;
        }

        $existing = User::where('email', $email)->first();

        if ($existing) {
            if ($existing->role === 'admin') {
                $this->info("{$email} is already an admin.");
                return self::SUCCESS;
            }

            if (! $this->confirm("{$email} already exists. Make this user an admin?", true)) {
                return self::FAILURE;
            }

            $existing->forceFill(['role' => 'admin'])->save();
            $this->info("{$email} is now an admin.");
            return self::SUCCESS;
        }

        $name = $this->ask('Full name');
        $password = $this->secret('Password (at least 8 characters)');
        $confirm = $this->secret('Repeat the password');

        if (! $name || strlen((string) $password) < 8) {
            $this->error('A name and a password of at least 8 characters are required.');
            return self::FAILURE;
        }

        if ($password !== $confirm) {
            $this->error('The passwords do not match.');
            return self::FAILURE;
        }

        User::forceCreate([
            'name' => $name,
            'email' => $email,
            'password' => Hash::make($password),
            'role' => 'admin',
        ]);

        $this->info("Admin account created for {$email}.");
        return self::SUCCESS;
    }
}
