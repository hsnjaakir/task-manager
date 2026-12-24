<?php

namespace Tests\Feature;

use App\Models\Project;
use App\Models\User;
use App\Notifications\TaskAssigned;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Notification;
use Laravel\Sanctum\Sanctum;
use Tests\TestCase;

/**
 * Checks the behaviour that production depends on: health check, sign-up
 * switch, login rate limit, the task API, queued emails and the admin command.
 */
class DeploymentReadinessTest extends TestCase
{
    use RefreshDatabase;

    public function test_health_check_reports_ok(): void
    {
        $this->getJson('/api/health')->assertOk()->assertJson(['status' => 'ok']);
    }

    public function test_registration_works_when_enabled(): void
    {
        config(['app.allow_registration' => true]);

        $this->postJson('/api/register', [
            'name' => 'Rahim',
            'email' => 'rahim@example.com',
            'password' => 'secret123',
            'password_confirmation' => 'secret123',
        ])->assertCreated()->assertJsonStructure(['user', 'token']);

        $this->assertSame('user', User::where('email', 'rahim@example.com')->value('role'));
    }

    public function test_registration_can_be_closed(): void
    {
        config(['app.allow_registration' => false]);

        $this->postJson('/api/register', [
            'name' => 'Rahim',
            'email' => 'rahim@example.com',
            'password' => 'secret123',
            'password_confirmation' => 'secret123',
        ])->assertForbidden();

        $this->assertDatabaseMissing('users', ['email' => 'rahim@example.com']);
    }

    public function test_login_is_rate_limited(): void
    {
        User::factory()->create(['email' => 'karim@example.com']);

        for ($i = 0; $i < 10; $i++) {
            $this->postJson('/api/login', ['email' => 'karim@example.com', 'password' => 'wrong'])
                ->assertStatus(422);
        }

        $this->postJson('/api/login', ['email' => 'karim@example.com', 'password' => 'wrong'])
            ->assertStatus(429);
    }

    public function test_user_can_create_and_filter_tasks_by_project(): void
    {
        $user = User::factory()->create(['role' => 'user']);
        $project = Project::create(['name' => 'Launch', 'color' => '#3b55e6', 'user_id' => $user->id]);
        Sanctum::actingAs($user);

        $this->postJson('/api/tasks', ['title' => 'In project', 'project_id' => $project->id])
            ->assertCreated()
            ->assertJsonPath('project.name', 'Launch');
        $this->postJson('/api/tasks', ['title' => 'No project'])->assertCreated();

        $this->getJson('/api/tasks')->assertOk()->assertJsonCount(2);
        $this->getJson('/api/tasks?project_id='.$project->id)
            ->assertOk()
            ->assertJsonCount(1)
            ->assertJsonPath('0.title', 'In project');
    }

    public function test_single_task_url_does_not_crash(): void
    {
        Sanctum::actingAs(User::factory()->create());

        $status = $this->getJson('/api/tasks/1')->status();
        $this->assertNotSame(500, $status);
    }

    public function test_assignment_email_is_queued(): void
    {
        Notification::fake();
        $admin = User::factory()->create(['role' => 'admin']);
        $member = User::factory()->create(['role' => 'user']);
        Sanctum::actingAs($admin);

        $this->postJson('/api/tasks', ['title' => 'Prepare report', 'user_id' => $member->id])
            ->assertCreated();

        Notification::assertSentTo($member, TaskAssigned::class);
        $this->assertInstanceOf(ShouldQueue::class, new TaskAssigned(new \App\Models\Task(), 'Admin'));
    }

    public function test_create_admin_command_promotes_existing_user(): void
    {
        $user = User::factory()->create(['email' => 'owner@example.com', 'role' => 'user']);

        $this->artisan('app:create-admin', ['email' => 'owner@example.com'])
            ->expectsConfirmation('owner@example.com already exists. Make this user an admin?', 'yes')
            ->assertSuccessful();

        $this->assertSame('admin', $user->fresh()->role);
    }

    public function test_create_admin_command_creates_new_admin(): void
    {
        $this->artisan('app:create-admin', ['email' => 'boss@example.com'])
            ->expectsQuestion('Full name', 'Boss')
            ->expectsQuestion('Password (at least 8 characters)', 'longpassword')
            ->expectsQuestion('Repeat the password', 'longpassword')
            ->assertSuccessful();

        $this->assertSame('admin', User::where('email', 'boss@example.com')->value('role'));
    }
}
