# Task Management System

A full-stack **Task Management System** built with:
- **Laravel 10** (Backend API)
- **Vue 3 + Vite** (Frontend)
- **MySQL** (Database)

---

## 🚀 Features
- User authentication (login/register)
- Create, update, and delete tasks
- Mark tasks as completed or pending
- Assign priority and deadlines
- Filter and search tasks
- Responsive UI with Vue 3

---

## 🛠️ Tech Stack
**Backend**
- Laravel 10 (PHP 8.1 required at least)
- Sanctum for API auth
- MySQL
- Composer

**Frontend**
- Vue 3 + Vite
- Pinia (State Management)
- Vue Router
- TailwindCSS
- Axios (for API calls)

**Other**
- Docker (optional for containerized setup)
- Git for version control

---

## ⚙️ Installation

### 1. Clone the repository
```bash
git clone https://github.com/your-username/task-manager.git
cd task-manager


---

## 🚢 Deployment

Production runs on one Ubuntu server: Nginx serves the Vue build at `/` and Laravel at `/api`, with MySQL, a queue worker for emails and cron for the daily reminder. GitHub Actions tests every push to `main` and deploys when tests pass.

Start with the step-by-step [deployment guide](deploy/DEPLOYMENT-GUIDE.md): what to buy, server setup, GitHub Actions, first deploy and day-to-day running. [`deploy/README.md`](deploy/README.md) lists the deployment files.
