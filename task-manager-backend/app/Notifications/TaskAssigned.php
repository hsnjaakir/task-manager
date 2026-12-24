<?php

namespace App\Notifications;

use App\Models\Task;
use Illuminate\Bus\Queueable;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Notifications\Messages\MailMessage;
use Illuminate\Notifications\Notification;

class TaskAssigned extends Notification implements ShouldQueue
{
    use Queueable;

    /**
     * Sent by the queue worker, so API requests never wait on the mail server.
     * Retried up to 3 times if the mail server is briefly unavailable.
     */
    public int $tries = 3;

    public int $backoff = 60;

    /** Skip quietly if the task was deleted before the email went out. */
    public bool $deleteWhenMissingModels = true;

    public function __construct(
        public Task $task,
        public string $assignedByName
    ) {}

    /**
     * Deliver over both the in-app bell (database) and email.
     */
    public function via(object $notifiable): array
    {
        return ['database', 'mail'];
    }

    public function toMail(object $notifiable): MailMessage
    {
        return (new MailMessage)
            ->subject('A task was assigned to you: ' . $this->task->title)
            ->greeting('Hi ' . $notifiable->name . ',')
            ->line($this->assignedByName . ' assigned you a task.')
            ->line('Task: ' . $this->task->title)
            ->when($this->task->due_date, fn ($m) => $m->line('Due: ' . $this->task->due_date))
            ->action('View task', url('/dashboard'))
            ->line('Stay on top of your work with Taskline.');
    }

    /**
     * Stored as JSON in the notifications table; read by the in-app bell.
     */
    public function toArray(object $notifiable): array
    {
        return [
            'type'        => 'task_assigned',
            'task_id'     => $this->task->id,
            'task_title'  => $this->task->title,
            'assigned_by' => $this->assignedByName,
            'message'     => $this->assignedByName . ' assigned you "' . $this->task->title . '"',
        ];
    }
}
