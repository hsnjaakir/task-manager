<?php

use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Route;
use App\Http\Controllers\Api\AuthController;
use App\Http\Controllers\Api\TaskController;
use App\Http\Controllers\Api\UserController;
use App\Http\Controllers\Api\ProjectController;
use App\Http\Controllers\Api\NotificationController;

/*
|--------------------------------------------------------------------------
| API Routes
|--------------------------------------------------------------------------
|
| Here is where you can register API routes for your application. These
| routes are loaded by the RouteServiceProvider and all of them will
| be assigned to the "api" middleware group. Make something great!
|
*/


// Given routes for testing the app whether it is running or not
// Route::middleware('auth:sanctum')->get('/user', function (Request $request) {
//     return $request->user();
// });

// Route::get('/home', function () {
//     return response()->json([
//         'message' => 'Hello Home page!! Message from Laravel API'
//     ]);
// });

// Route::get('/about', function () {
//     return response()->json([
//         'message' => 'Hello About page!! Message from Laravel API'
//     ]);
// });


// Health check for uptime monitors and deploy verification
Route::get('/health', function () {
    try {
        DB::connection()->getPdo();
    } catch (\Throwable $e) {
        return response()->json(['status' => 'error', 'database' => 'unreachable'], 503);
    }

    return response()->json(['status' => 'ok']);
});

Route::middleware('auth:sanctum')->group(function () {
    // There is no single-task endpoint (TaskController has no show method)
    Route::apiResource('tasks', TaskController::class)->except('show');
    Route::apiResource('projects', ProjectController::class);

    // Notifications (in-app bell)
    Route::get('/notifications', [NotificationController::class, 'index']);
    Route::post('/notifications/{id}/read', [NotificationController::class, 'markAsRead']);
    Route::post('/notifications/read-all', [NotificationController::class, 'markAllAsRead']);
});



// The working routes
// Limited to 10 attempts a minute per email + IP to slow down password guessing
Route::middleware('throttle:auth')->group(function () {
    Route::post('/register', [AuthController::class, 'register']);
    Route::post('/login', [AuthController::class, 'login']);
});

Route::middleware('auth:sanctum')->group(function () {
    Route::get('/me', [AuthController::class, 'me']);
    Route::post('/logout', [AuthController::class, 'logout']);
});

Route::middleware('auth:sanctum')->get('/users', [UserController::class, 'index']);
Route::middleware('auth:sanctum')->get('/users/{id}', [UserController::class, 'show']);
