package com.reactnativetdlib.tdlibclient;

import android.util.Log;

import com.facebook.react.bridge.Promise;
import com.facebook.react.bridge.ReactApplicationContext;
import com.facebook.react.bridge.ReactContextBaseJavaModule;
import com.facebook.react.bridge.ReactMethod;
import com.facebook.react.bridge.ReadableMap;
import com.facebook.react.bridge.ReadableType;

import com.facebook.react.bridge.Arguments;
import com.facebook.react.bridge.WritableMap;
import com.facebook.react.bridge.WritableArray;
import com.facebook.react.bridge.ReadableArray;

import com.google.gson.Gson;

import org.drinkless.tdlib.Client;
import org.drinkless.tdlib.TdApi;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.Map;
import java.util.HashMap;
import org.json.JSONObject;
import com.facebook.react.modules.core.DeviceEventManagerModule;


import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;


import android.media.MediaMetadataRetriever;

import androidx.annotation.NonNull;



public class TdLibModule extends NativeTdLibSpec {
    private static final String TAG = "TdLibModule";
    private final Gson gson = TdLibJson.GSON;

    // ==================== Client lifecycle ====================
    // TDLib lets only one client open a database directory. A JS reload creates
    // a new module instance while the old instance's client still holds
    // td.binlog. The old instance detaches its client and asks it to close in
    // invalidate(); destroy() and a failed startTdLib detach their client the
    // same way. A client that logs out or closes stays the current client but
    // is registered as closing too. A closing client stays in CLOSING until
    // TDLib reports authorizationStateClosed, and new clients are created only
    // once CLOSING is empty (or its wait times out).
    private static final long CLOSE_TIMEOUT_SECONDS = 10;
    private static final Set<CountDownLatch> CLOSING = new HashSet<>();
    private static final ExecutorService CLOSE_WAITER = Executors.newSingleThreadExecutor();

    // td_json_client_receive blocks for up to RECEIVE_TIMEOUT_SECONDS, so it
    // waits here and not on the native modules thread. One thread keeps
    // concurrent receives in call order, like iOS's receive lock.
    private static final long RECEIVE_TIMEOUT_SECONDS = 10;
    private static final ExecutorService RECEIVE_WAITER = Executors.newSingleThreadExecutor();

    // State of one TDLib client. Its update handler touches only this object,
    // so a detached client never feeds the next client's queue or start.
    private static final class ClientState {
        // Updates and td_json_client_send results, read by td_json_client_receive.
        final LinkedBlockingQueue<String> received = new LinkedBlockingQueue<>();
        // True once startTdLib owns the client: updates go to tdlib-update instead.
        volatile boolean emitsUpdates;
        // The fields below are guarded by clientLock.
        boolean parametersSet;      // setTdlibParameters succeeded
        boolean closing;            // logging out or closing; registered in CLOSING
        List<Promise> startWaiters; // non-null while startTdLib sets parameters
    }

    private final Object clientLock = new Object();
    private volatile Client client;          // written under clientLock
    private CountDownLatch clientClosed;     // guarded by clientLock; released when `client` closes
    private ClientState clientState;         // guarded by clientLock; set together with `client`
    // A closed td_json_client_create client whose queue still holds updates and
    // replies (up to authorizationStateClosed). td_json_client_receive drains it
    // before it reports that there is no client, as iOS returns the Closed
    // update before it tears the client down. Guarded by clientLock.
    private ClientState drainingState;
    private volatile boolean invalidated;    // written under clientLock

    private final ReactApplicationContext reactContext;
    public TdLibModule(ReactApplicationContext context) {
        super(context);
        this.reactContext = context;
    }

    @Override
    public String getName() {
        return "TdLibModule";
    }

    @Override
    public void invalidate() {
        Client detached;
        synchronized (clientLock) {
            invalidated = true;
            detached = detachClient();
        }
        if (detached != null) {
            detached.send(new TdApi.Close(), ignored -> {});
        }
        super.invalidate();
    }

    private static boolean isClosedUpdate(TdApi.Object object) {
        return object instanceof TdApi.UpdateAuthorizationState
            && ((TdApi.UpdateAuthorizationState) object).authorizationState
                instanceof TdApi.AuthorizationStateClosed;
    }

    private static boolean isClosingUpdate(TdApi.Object object) {
        if (!(object instanceof TdApi.UpdateAuthorizationState)) {
            return false;
        }
        TdApi.AuthorizationState state = ((TdApi.UpdateAuthorizationState) object).authorizationState;
        return state instanceof TdApi.AuthorizationStateLoggingOut
            || state instanceof TdApi.AuthorizationStateClosing;
    }

    // Creates the module's client. Call with clientLock held, after checking
    // `invalidated`. With `emitsUpdates` the updates go to tdlib-update (the
    // startTdLib client); otherwise they queue up for td_json_client_receive.
    private void createClientLocked(boolean emitsUpdates) {
        drainingState = null;
        final CountDownLatch closed = new CountDownLatch(1);
        final ClientState state = new ClientState();
        state.emitsUpdates = emitsUpdates;
        final Client[] self = new Client[1];
        self[0] = Client.create(object -> {
            if (state.emitsUpdates) {
                emitUpdate(object);
            } else {
                state.received.offer(gson.toJson(object));
            }
            if (isClosingUpdate(object)) {
                // Covers logOut, close and a session terminated elsewhere.
                markClosing(state);
            }
            if (isClosedUpdate(object)) {
                synchronized (clientLock) {
                    // A logout closes the current client; a detached one is already gone.
                    if (client == self[0]) {
                        client = null;
                        clientClosed = null;
                        clientState = null;
                        if (!state.emitsUpdates) {
                            drainingState = state;
                        }
                    }
                }
                closed.countDown();
                synchronized (CLOSING) {
                    CLOSING.remove(closed);
                }
            }
        }, null, null);
        client = self[0];
        clientClosed = closed;
        clientState = state;
    }

    // Registers the current client as closing, so startTdLib waits for
    // authorizationStateClosed and does not resolve "already started" on a
    // client that is going away. It stays the current client until then, so
    // calls still reach it, as on iOS.
    private void markClosing(ClientState state) {
        synchronized (clientLock) {
            if (state == null || clientState != state || state.closing) {
                return;
            }
            state.closing = true;
            synchronized (CLOSING) {
                CLOSING.add(clientClosed);
            }
        }
    }

    // Detaches the current client and registers it as closing. The caller
    // makes it close (Close or Destroy). Returns null if there is no client.
    private Client detachClient() {
        synchronized (clientLock) {
            Client c = client;
            if (c == null) {
                return null;
            }
            // Added under clientLock, so the close handler (which takes the
            // lock first) can only remove it after this.
            synchronized (CLOSING) {
                CLOSING.add(clientClosed);
            }
            client = null;
            clientClosed = null;
            clientState = null;
            return c;
        }
    }

    // Detaches `c` only if it is still the current client, so a late callback
    // of an old client never detaches a newer one.
    private Client detachIfCurrent(Client c) {
        synchronized (clientLock) {
            return client == c ? detachClient() : null;
        }
    }

    private static boolean hasClosingClients() {
        synchronized (CLOSING) {
            return !CLOSING.isEmpty();
        }
    }

    private static void awaitClosingClients() throws InterruptedException {
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(CLOSE_TIMEOUT_SECONDS);
        List<CountDownLatch> pending;
        synchronized (CLOSING) {
            pending = new ArrayList<>(CLOSING);
        }
        for (CountDownLatch latch : pending) {
            long left = deadline - System.nanoTime();
            if (left <= 0 || !latch.await(left, TimeUnit.NANOSECONDS)) {
                Log.w(TAG, "A previous TDLib client did not close in " + CLOSE_TIMEOUT_SECONDS + " s");
            }
            // Forget it either way so later starts do not wait for it again.
            synchronized (CLOSING) {
                CLOSING.remove(latch);
            }
        }
    }

    // Runs `action` once no closing client holds the database. When there is
    // something to wait for, the wait runs on CLOSE_WAITER so other native
    // modules are not blocked.
    private static void whenDatabaseFree(Promise promise, Runnable action) {
        if (!hasClosingClients()) {
            action.run();
            return;
        }
        CLOSE_WAITER.execute(() -> {
            try {
                awaitClosingClients();
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                promise.reject("TDLIB_WAIT_INTERRUPTED", "Interrupted while waiting for the previous TDLib client to close");
                return;
            }
            action.run();
        });
    }

    private static void rejectInvalidated(Promise promise) {
        promise.reject("MODULE_INVALIDATED", "The React Native runtime that owns this module was reloaded or destroyed");
    }

    // Sends a TDLib update to JS as tdlib-update.
    private void emitUpdate(TdApi.Object object) {
        // During a reload the runtime is torn down before invalidate()
        // runs, so check both.
        ReactApplicationContext context = getReactApplicationContext();
        if (!invalidated && context.hasActiveReactInstance()) {
            WritableMap map = Arguments.createMap();
            String json = gson.toJson(object);

            // Match iOS: TDLib-style camelCase type and raw=direct TDLib JSON
            String simple = object.getClass().getSimpleName();
            String type = simple.isEmpty()
                ? simple
                : Character.toLowerCase(simple.charAt(0)) + simple.substring(1);

            map.putString("type", type);
            map.putString("raw", json);

            context
                .getJSModule(DeviceEventManagerModule.RCTDeviceEventEmitter.class)
                .emit("tdlib-update", map);
        }
    }

    // ==================== Request helpers ====================
    // Every TDLib error rejects with the TDLib code as a string and TDLib's
    // message, the same as iOS.

    private static boolean rejectIfError(TdApi.Object object, Promise promise) {
        if (object instanceof TdApi.Error) {
            TdApi.Error error = (TdApi.Error) object;
            promise.reject(String.valueOf(error.code), error.message);
            return true;
        }
        return false;
    }

    private static void rejectNoClient(Promise promise) {
        promise.reject("CLIENT_NOT_INITIALIZED", "TDLib client is not initialized");
    }

    private static void rejectInvalidInput(Promise promise, String message) {
        promise.reject("INVALID_INPUT", message);
    }

    // Returns the client to use for the whole call, or rejects
    // CLIENT_NOT_INITIALIZED and returns null. Callbacks send follow-up
    // requests on this client: the field may change meanwhile, and a closed or
    // detached client still answers (with an error), so the promise settles.
    private Client requireClient(Promise promise) {
        Client c = client;
        if (c == null) {
            rejectNoClient(promise);
        }
        return c;
    }

    // Sends `request` on `c`. A TDLib error rejects the promise and any other
    // result goes to `onSuccess`. An exception thrown in `onSuccess` rejects
    // too, so the promise always settles.
    private static void sendRequest(Client c, TdApi.Function request, Promise promise, Client.ResultHandler onSuccess) {
        c.send(request, object -> {
            if (!rejectIfError(object, promise)) {
                onSuccess.onResult(object);
            }
        }, e -> promise.reject("CALLBACK_EXCEPTION", e.getMessage()));
    }

    // {raw: <TDLib JSON>}, the shape of iOS sendTdLibRequestWithRawResult.
    private WritableMap rawResult(TdApi.Object object) {
        WritableMap result = Arguments.createMap();
        result.putString("raw", gson.toJson(object));
        return result;
    }

    private Client.ResultHandler resolveRaw(Promise promise) {
        return object -> promise.resolve(rawResult(object));
    }

    private Client.ResultHandler resolveJson(Promise promise) {
        return object -> promise.resolve(gson.toJson(object));
    }

    // Joins JSON objects into a JSON array, skipping missing entries.
    private static String joinJsonArray(String[] items) {
        StringBuilder sb = new StringBuilder("[");
        boolean first = true;
        for (String item : items) {
            if (item != null) {
                if (!first) sb.append(",");
                sb.append(item);
                first = false;
            }
        }
        sb.append("]");
        return sb.toString();
    }

    // Missing or "", as iOS TdLibNonEmptyString (whitespace counts as text).
    private static boolean isEmpty(String s) {
        return s == null || s.isEmpty();
    }

    // Reads a string or number argument as a string; null when it is missing
    // or of another type.
    private static String readString(ReadableMap map, String key) {
        if (map == null || !map.hasKey(key) || map.isNull(key)) {
            return null;
        }
        ReadableType type = map.getType(key);
        if (type == ReadableType.String) {
            return map.getString(key);
        }
        if (type == ReadableType.Number) {
            double d = map.getDouble(key);
            return d == Math.rint(d) ? String.valueOf((long) d) : String.valueOf(d);
        }
        return null;
    }

    // Options objects, as on iOS: a missing (or null) option gives the default
    // and unknown keys are ignored. A known option of the wrong type throws
    // InvalidOptionException, which the method turns into INVALID_INPUT
    // before anything is sent. Java's double-to-int cast saturates, like
    // iOS TdLibInt.
    private static final class InvalidOptionException extends IllegalArgumentException {
        InvalidOptionException(String message) {
            super(message);
        }
    }

    private static boolean isMissing(ReadableMap options, String key) {
        return options == null || !options.hasKey(key) || options.isNull(key);
    }

    // Null when missing.
    private static String optionString(ReadableMap options, String key) {
        return fieldString(options, "options.", key);
    }

    private static double optionNumber(ReadableMap options, String key, double fallback) {
        return fieldNumber(options, "options.", key, fallback);
    }

    private static boolean optionBoolean(ReadableMap options, String key, boolean fallback) {
        return fieldBoolean(options, "options.", key, fallback);
    }

    // The same rules for any object; `prefix` names it in the message, such
    // as "options." or "items[0].".
    private static String fieldString(ReadableMap map, String prefix, String key) {
        if (isMissing(map, key)) {
            return null;
        }
        if (map.getType(key) != ReadableType.String) {
            throw new InvalidOptionException(prefix + key + " must be a string");
        }
        return map.getString(key);
    }

    private static double fieldNumber(ReadableMap map, String prefix, String key, double fallback) {
        if (isMissing(map, key)) {
            return fallback;
        }
        double value = map.getType(key) == ReadableType.Number ? map.getDouble(key) : Double.NaN;
        if (Double.isNaN(value) || Double.isInfinite(value)) {
            throw new InvalidOptionException(prefix + key + " must be a number");
        }
        return value;
    }

    private static boolean fieldBoolean(ReadableMap map, String prefix, String key, boolean fallback) {
        if (isMissing(map, key)) {
            return fallback;
        }
        if (map.getType(key) != ReadableType.Boolean) {
            throw new InvalidOptionException(prefix + key + " must be a boolean");
        }
        return map.getBoolean(key);
    }

    // options.limit clamped to 1..max.
    private static int optionLimit(ReadableMap options, double fallback, int max) {
        double limit = optionNumber(options, "limit", fallback);
        return (int) Math.max(1, Math.min(limit, max));
    }

    // Plain text without entities; null for missing or "".
    private static TdApi.FormattedText plainText(String text) {
        return isEmpty(text) ? null : new TdApi.FormattedText(text, null);
    }

    // A non-empty array of numbers, else null.
    private static long[] messageIdArray(ReadableArray array) {
        if (array == null || array.size() == 0) {
            return null;
        }
        for (int i = 0; i < array.size(); i++) {
            if (array.getType(i) != ReadableType.Number) {
                return null;
            }
        }
        return toLongArray(array);
    }

    private static long[] toLongArray(ReadableArray array) {
        long[] ids = new long[array.size()];
        for (int i = 0; i < ids.length; i++) {
            ids[i] = (long) array.getDouble(i);
        }
        return ids;
    }

    // ==================== Base API ====================
    @Override
    @ReactMethod
    public void td_json_client_create(Promise promise) {
        whenDatabaseFree(promise, () -> {
            try {
                synchronized (clientLock) {
                    if (invalidated) {
                        rejectInvalidated(promise);
                        return;
                    }
                    if (client != null) {
                        promise.resolve("TDLib client already exists");
                        return;
                    }
                    // Updates queue up for td_json_client_receive.
                    createClientLocked(false);
                }
                promise.resolve("TDLib client created");
            } catch (Exception e) {
                promise.reject("CREATE_CLIENT_ERROR", e.getMessage());
            }
        });
    }

    @Override
    @ReactMethod
    public void td_json_client_execute(ReadableMap request, Promise promise) {
        try {
            if (client == null) {
                rejectNoClient(promise);
                return;
            }
            if (request == null) {
                rejectInvalidInput(promise, "request must be provided");
                return;
            }

            TdApi.Function function;
            try {
                function = TdLibJson.toFunction(request.toHashMap());
            } catch (TdLibJson.InvalidRequestException e) {
                rejectInvalidInput(promise, e.getMessage());
                return;
            }

            TdApi.Object response = Client.execute(function);
            if (response != null) {
                promise.resolve(gson.toJson(response));
            } else {
                promise.reject("EXECUTE_ERROR", "No response from TDLib");
            }
        } catch (Client.ExecutionException e) {
            promise.reject(String.valueOf(e.error.code), e.error.message);
        } catch (Exception e) {
            promise.reject("EXECUTE_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void td_json_client_send(ReadableMap request, Promise promise) {
        try {
            Client c;
            ClientState state;
            synchronized (clientLock) {
                c = client;
                state = clientState;
            }
            if (c == null) {
                rejectNoClient(promise);
                return;
            }
            if (request == null) {
                rejectInvalidInput(promise, "request must be provided");
                return;
            }

            Map<String, Object> requestMap = request.toHashMap();
            TdApi.Function function;
            try {
                function = TdLibJson.toFunction(requestMap);
            } catch (TdLibJson.InvalidRequestException e) {
                rejectInvalidInput(promise, e.getMessage());
                return;
            }

            // Fire-and-forget, as in the TDLib C API. On a td_json_client_create
            // client the result goes to td_json_client_receive with the
            // caller's @extra, as TDLib JSON returns it. A startTdLib client
            // has no receive queue, so its results are dropped.
            if (state.emitsUpdates) {
                c.send(function, null, null);
            } else {
                final Object extra = requestMap.get("@extra");
                c.send(function, object -> {
                    // Once startTdLib adopts the client nothing reads the queue.
                    if (!state.emitsUpdates) {
                        state.received.offer(TdLibJson.toJsonWithExtra(object, extra));
                    }
                });
            }
            promise.resolve("Request sent successfully");
        } catch (Exception e) {
            promise.reject("SEND_EXCEPTION", e.getMessage());
        }
    }

    // Sends any TDLib function and resolves with its result as TDLib JSON, or
    // rejects with the TDLib error. The caller's "@extra" is not passed on.
    @Override
    @ReactMethod
    public void invoke(ReadableMap request, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (request == null) {
                rejectInvalidInput(promise, "request must be an object with a string \"@type\"");
                return;
            }

            TdApi.Function function;
            try {
                function = TdLibJson.toFunction(request.toHashMap());
            } catch (TdLibJson.InvalidRequestException e) {
                rejectInvalidInput(promise, e.getMessage());
                return;
            }

            sendRequest(c, function, promise, resolveJson(promise));
        } catch (Exception e) {
            promise.reject("INVOKE_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getTextEntities(String text, Promise promise) {
        try {
            // Empty text is valid here (no entities); only a missing value is not.
            if (text == null) {
                rejectInvalidInput(promise, "text must be a string");
                return;
            }
            TdApi.Object response = Client.execute(new TdApi.GetTextEntities(text));
            if (response != null) {
                promise.resolve(gson.toJson(response));
            } else {
                promise.reject("GET_TEXT_ENTITIES_ERROR", "No response from TDLib");
            }
        } catch (Client.ExecutionException e) {
            promise.reject(String.valueOf(e.error.code), e.error.message);
        } catch (Exception e) {
            promise.reject("GET_TEXT_ENTITIES_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void td_json_client_receive(Promise promise) {
        final ClientState state;
        String drained = null;
        synchronized (clientLock) {
            if (client == null) {
                if (drainingState != null) {
                    drained = drainingState.received.poll();
                    if (drained == null) {
                        drainingState = null;
                    }
                }
                state = null;
            } else {
                state = clientState;
            }
        }
        if (state == null) {
            if (drained != null) {
                promise.resolve(drained);
            } else {
                rejectNoClient(promise);
            }
            return;
        }
        if (state.emitsUpdates) {
            promise.reject("RECEIVE_LOOP_ACTIVE",
                "Cannot use td_json_client_receive while the high-level API (startTdLib) is active. "
                + "Use NativeEventEmitter to listen for 'tdlib-update' events instead.");
            return;
        }

        RECEIVE_WAITER.execute(() -> {
            try {
                String next = state.received.poll(RECEIVE_TIMEOUT_SECONDS, TimeUnit.SECONDS);
                if (next != null) {
                    promise.resolve(next);
                } else {
                    promise.reject("RECEIVE_ERROR", "No response from TDLib");
                }
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                promise.reject("RECEIVE_EXCEPTION", "Interrupted while waiting for TDLib");
            }
        });
    }

    // ==================== High-Level API ====================

    @Override
    @ReactMethod
    public void startTdLib(ReadableMap parameters, Promise promise) {
        final TdApi.SetTdlibParameters request;
        try {
            // Built before any client exists, so bad input leaves nothing behind.
            request = buildTdlibParameters(parameters);
        } catch (IllegalArgumentException e) {
            rejectInvalidInput(promise, e.getMessage());
            return;
        } catch (Exception e) {
            promise.reject("TDLIB_PARAMS_EXCEPTION", e.getMessage());
            return;
        }
        // Waits for a client that is logging out, closing or being destroyed.
        whenDatabaseFree(promise, () -> startTdLibNow(request, promise));
    }

    private void startTdLibNow(TdApi.SetTdlibParameters request, Promise promise) {
        Client c = null;
        ClientState state = null;
        try {
            final boolean adopted;
            synchronized (clientLock) {
                if (invalidated) {
                    rejectInvalidated(promise);
                    return;
                }
                if (client != null && clientState.closing) {
                    boolean waiting;
                    synchronized (CLOSING) {
                        waiting = CLOSING.contains(clientClosed);
                    }
                    if (waiting) {
                        // It started closing after this call checked CLOSING: wait for it.
                        whenDatabaseFree(promise, () -> startTdLibNow(request, promise));
                        return;
                    }
                    // The wait for it timed out. Give up on it, as a reload does,
                    // and silence it so its late Closed update does not look
                    // like the new session closing.
                    clientState.emitsUpdates = false;
                    client = null;
                    clientClosed = null;
                    clientState = null;
                }
                if (client != null) {
                    if (clientState.parametersSet) {
                        promise.resolve("TDLib already started");
                        return;
                    }
                    if (clientState.startWaiters != null) {
                        // Another startTdLib is setting the parameters; share its result.
                        clientState.startWaiters.add(promise);
                        return;
                    }
                    // A td_json_client_create client: startTdLib takes it over.
                    adopted = true;
                } else {
                    adopted = false;
                }
                setLogVerbosity();
                if (!adopted) {
                    createClientLocked(true);
                }
                c = client;
                state = clientState;
                state.emitsUpdates = true;
                // td_json_client_receive is closed to it from now on, so
                // nothing would ever drain what is queued.
                state.received.clear();
                state.startWaiters = new ArrayList<>();
                state.startWaiters.add(promise);
            }

            if (adopted) {
                // The caller may have set the parameters through td_json_client_send.
                final Client fc = c;
                final ClientState fs = state;
                fc.send(new TdApi.GetAuthorizationState(), object -> {
                    if (object instanceof TdApi.AuthorizationStateWaitTdlibParameters) {
                        sendTdlibParameters(fc, fs, request);
                    } else if (object instanceof TdApi.Error) {
                        TdApi.Error error = (TdApi.Error) object;
                        failStart(fc, fs, String.valueOf(error.code), error.message);
                    } else {
                        // Parameters already set: same answer as a second startTdLib.
                        finishStart(fs, "TDLib already started");
                    }
                }, e -> failStart(fc, fs, "TDLIB_START_ERROR", e.getMessage()));
            } else {
                sendTdlibParameters(c, state, request);
            }
        } catch (Exception e) {
            if (state != null) {
                failStart(c, state, "TDLIB_START_ERROR", e.getMessage());
            } else {
                promise.reject("TDLIB_START_ERROR", e.getMessage());
            }
        }
    }

    // TDLib logs nothing but fatal errors by default, as on iOS.
    private static void setLogVerbosity() {
        try {
            Client.execute(new TdApi.SetLogVerbosityLevel(0));
        } catch (Client.ExecutionException e) {
            Log.w(TAG, "setLogVerbosityLevel failed: " + e.getMessage());
        }
    }

    private void sendTdlibParameters(Client c, ClientState state, TdApi.SetTdlibParameters request) {
        c.send(request, object -> {
            if (object instanceof TdApi.Error) {
                TdApi.Error error = (TdApi.Error) object;
                failStart(c, state, String.valueOf(error.code), error.message);
            } else {
                finishStart(state, "TDLib parameters set successfully");
            }
        }, e -> failStart(c, state, "TDLIB_START_ERROR", e.getMessage()));
    }

    private void finishStart(ClientState state, String message) {
        List<Promise> waiters;
        synchronized (clientLock) {
            state.parametersSet = true;
            waiters = state.startWaiters;
            state.startWaiters = null;
        }
        if (waiters != null) {
            for (Promise p : waiters) {
                p.resolve(message);
            }
        }
    }

    // Closes a client whose start failed, so the next startTdLib creates a
    // fresh one and sends setTdlibParameters again. detachClient registers it
    // as closing, so that start waits until it has closed.
    private void failStart(Client c, ClientState state, String code, String message) {
        List<Promise> waiters;
        Client detached;
        synchronized (clientLock) {
            waiters = state.startWaiters;
            state.startWaiters = null;
            // Its closing updates mean nothing to the app.
            state.emitsUpdates = false;
            detached = c != null ? detachIfCurrent(c) : null;
        }
        if (detached != null) {
            detached.send(new TdApi.Close(), ignored -> {});
        }
        if (waiters != null) {
            for (Promise p : waiters) {
                p.reject(code, message);
            }
        }
    }

    @Override
    @ReactMethod
    public void getAuthorizationState(Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            sendRequest(c, new TdApi.GetAuthorizationState(), promise, object -> {
                if (object instanceof TdApi.AuthorizationState) {
                    try {
                        Map<String, Object> responseMap = new HashMap<>();
                        String originalType = object.getClass().getSimpleName();
                        String formattedType = originalType.substring(0, 1).toLowerCase() + originalType.substring(1);

                        responseMap.put("@type", formattedType);
                        promise.resolve(new JSONObject(responseMap).toString());
                    } catch (Exception e) {
                        promise.reject("JSON_CONVERT_ERROR", "Error converting object to JSON: " + e.getMessage());
                    }
                } else {
                    promise.reject("AUTH_STATE_UNEXPECTED_RESPONSE", "Unexpected response from TDLib.");
                }
            });
        } catch (Exception e) {
            promise.reject("GET_AUTH_STATE_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void login(ReadableMap userDetails, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            String countryCode = readString(userDetails, "countrycode");
            String phoneNumber = readString(userDetails, "phoneNumber");
            if (countryCode == null || phoneNumber == null) {
                rejectInvalidInput(promise, "Both countrycode and phoneNumber must be provided");
                return;
            }

            TdApi.SetAuthenticationPhoneNumber authPhoneNumber = new TdApi.SetAuthenticationPhoneNumber();
            authPhoneNumber.phoneNumber = countryCode + phoneNumber;

            sendRequest(c, authPhoneNumber, promise, object -> promise.resolve("Phone number set successfully"));
        } catch (Exception e) {
            promise.reject("LOGIN_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void verifyPhoneNumber(String code, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(code)) {
                rejectInvalidInput(promise, "otp must be provided");
                return;
            }

            TdApi.CheckAuthenticationCode checkCode = new TdApi.CheckAuthenticationCode();
            checkCode.code = code;

            sendRequest(c, checkCode, promise, object -> promise.resolve("Verification successful"));
        } catch (Exception e) {
            promise.reject("VERIFY_PHONE_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void verifyPassword(String password, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (password == null || password.isEmpty()) {
                rejectInvalidInput(promise, "password must be provided");
                return;
            }

            TdApi.CheckAuthenticationPassword checkPassword = new TdApi.CheckAuthenticationPassword();
            checkPassword.password = password;

            sendRequest(c, checkPassword, promise, object -> promise.resolve("Password verification successful"));
        } catch (Exception e) {
            promise.reject("PASSWORD_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void logout(Promise promise) {
        try {
            Client c;
            ClientState state;
            synchronized (clientLock) {
                c = client;
                state = clientState;
            }
            if (c == null) {
                rejectNoClient(promise);
                return;
            }
            sendRequest(c, new TdApi.LogOut(), promise, object -> {
                // TDLib closes the client after logging out. The loggingOut
                // update normally marks it already; this covers the rest, so
                // the next startTdLib waits for authorizationStateClosed.
                markClosing(state);
                promise.resolve("Logout successful");
            });
        } catch (Exception e) {
            promise.reject("LOGOUT_EXCEPTION", e.getMessage());
        }
    }

@Override
@ReactMethod
public void destroy(Promise promise) {
    try {
        Client c = requireClient(promise);
        if (c == null) return;

        // Send TDLib Destroy request — destroys all local data without proper logout
        sendRequest(c, new TdApi.Destroy(), promise, object -> {
            if (object instanceof TdApi.Ok) {
                // TDLib is closing the client: detach it so the next
                // startTdLib waits for authorizationStateClosed.
                detachIfCurrent(c);
                promise.resolve("TDLib destroyed and local client reference cleared");
            } else {
                promise.reject("DESTROY_UNKNOWN", "Unknown response from TDLib");
            }
        });
    } catch (Exception e) {
        promise.reject("DESTROY_EXCEPTION", e.getMessage());
    }
}



    @Override
    @ReactMethod
    public void createPrivateChat(double userId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.CreatePrivateChat request = new TdApi.CreatePrivateChat((long) userId, false);
            // 'false' here means don't force creation if it already exists.

            sendRequest(c, request, promise, object -> {
                if (object instanceof TdApi.Chat) {
                    promise.resolve(gson.toJson(object));
                } else {
                    promise.reject("CREATE_PRIVATE_CHAT_UNKNOWN", "Unknown response type");
                }
            });
        } catch (Exception e) {
            promise.reject("CREATE_PRIVATE_CHAT_EXCEPTION", e.getMessage());
        }
    }


    @Override
    @ReactMethod
    public void getProfile(Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            sendRequest(c, new TdApi.GetMe(), promise, resolveJson(promise));
        } catch (Exception e) {
            promise.reject("GET_PROFILE_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getUserProfile(double userId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            sendRequest(c, new TdApi.GetUser((long) userId), promise, resolveJson(promise));
        } catch (Exception e) {
            promise.reject("GET_USER_PROFILE_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getUserFull(double userId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            // Resolves the userFullInfo JSON, as iOS does.
            sendRequest(c, new TdApi.GetUserFullInfo((long) userId), promise, resolveJson(promise));
        } catch (Exception e) {
            promise.reject("GET_USER_FULL_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getUserProfilePhotos(double userId, double offsetArg, double limitArg, Promise promise) {
        int offset = (int) offsetArg;
        int limit = (int) limitArg;
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.GetUserProfilePhotos request = new TdApi.GetUserProfilePhotos((long) userId, offset, limit);
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (Exception e) {
            promise.reject("GET_USER_PHOTOS_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getUsersCompat(ReadableArray userIds, Promise promise) {
        try {
            // Client first, as on iOS: the per-user requests below drop their
            // errors, so a missing client would look like "no users".
            Client c = requireClient(promise);
            if (c == null) return;
            if (userIds == null) {
                rejectInvalidInput(promise, "userIds must be an array");
                return;
            }
            for (int i = 0; i < userIds.size(); i++) {
                if (userIds.getType(i) != ReadableType.Number) {
                    rejectInvalidInput(promise, "userIds must contain only numbers");
                    return;
                }
            }
            if (userIds.size() == 0) {
                promise.resolve("[]");
                return;
            }

            final long[] ids = toLongArray(userIds);
            // Indexed slots keep the input order; users TDLib cannot find are
            // left out, as on iOS.
            final String[] users = new String[ids.length];
            final AtomicInteger remaining = new AtomicInteger(ids.length);

            for (int i = 0; i < ids.length; i++) {
                final int index = i;
                c.send(new TdApi.GetUser(ids[i]), object -> {
                    try {
                        if (object instanceof TdApi.User) {
                            users[index] = gson.toJson(object);
                        }
                    } finally {
                        if (remaining.decrementAndGet() == 0) {
                            promise.resolve(joinJsonArray(users));
                        }
                    }
                });
            }
        } catch (Throwable t) {
            promise.reject("GET_USERS_COMPAT_EXCEPTION", t.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getMessagesCompat(double chatId, ReadableArray messageIds, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (messageIds == null) {
                rejectInvalidInput(promise, "messageIds must be an array");
                return;
            }
            if (messageIds.size() == 0) {
                // The messages object TDLib returns for no ids, as on iOS.
                promise.resolve("{\"@type\":\"messages\",\"total_count\":0,\"messages\":[]}");
                return;
            }

            TdApi.GetMessages request = new TdApi.GetMessages((long) chatId, toLongArray(messageIds));
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (Throwable t) {
            promise.reject("GET_MESSAGES_COMPAT_EXCEPTION", t.getMessage());
        }
    }


@Override
@ReactMethod
public void searchPublicChat(String username, Promise promise) {
    Client c = requireClient(promise);
    if (c == null) return;
    final String trimmed = username != null ? username.trim() : "";
    final String clean = trimmed.startsWith("@") ? trimmed.substring(1) : trimmed;
    // Checked after stripping '@', so "@" alone is rejected here, as on iOS.
    if (clean.isEmpty()) {
        rejectInvalidInput(promise, "username must be a non-empty string");
        return;
    }

    try {
        TdApi.SearchPublicChat request = new TdApi.SearchPublicChat(clean);
        // Resolves the chat JSON (or whatever TDLib returned).
        sendRequest(c, request, promise, resolveJson(promise));
    } catch (Exception e) {
        promise.reject("SEARCH_PUBLIC_CHAT_EXCEPTION", e.getMessage() == null ? e.toString() : e.getMessage());
    }
}


@Override
@ReactMethod
public void searchChats(String query, double limitArg, Promise promise) {
    int limit = (int) limitArg;
    Client c = requireClient(promise);
    if (c == null) return;
    // An empty query is valid (TDLib returns recently found chats); null is not.
    if (query == null) {
        rejectInvalidInput(promise, "query must be a string");
        return;
    }
    final String q = query.trim();
    final int lim = Math.max(1, Math.min(limit, 50)); // sanitize limit

    try {
        TdApi.SearchChats req = new TdApi.SearchChats(q, null, lim);
        sendRequest(c, req, promise, resp -> {
            if (resp.getConstructor() == TdApi.Chats.CONSTRUCTOR) {
                TdApi.Chats chats = (TdApi.Chats) resp;
                long[] ids = chats.chatIds != null ? chats.chatIds : new long[0];
                if (ids.length == 0) {
                    promise.resolve("[]");
                    return;
                }
                // fetch each chat preserving order
                final String[] out = new String[ids.length];
                final CountDownLatch latch = new CountDownLatch(ids.length);
                for (int i = 0; i < ids.length; i++) {
                    final int index = i;
                    c.send(new TdApi.GetChat(ids[i]), chatObj -> {
                        try {
                            if (chatObj != null && chatObj.getConstructor() == TdApi.Chat.CONSTRUCTOR) {
                                out[index] = gson.toJson(chatObj);
                            }
                        } catch (Exception ignored) {}
                        finally { latch.countDown(); }
                    });
                }
                // Offload await to a worker thread so we don't block the TDLib callback dispatcher.
                new Thread(() -> {
                    try {
                        boolean completed = latch.await(10, TimeUnit.SECONDS);
                        if (!completed) {
                            promise.reject("SEARCHCHATS_TIMEOUT",
                                "Timed out waiting for chat details (" + latch.getCount() + " remaining)");
                            return;
                        }
                    } catch (InterruptedException ignored) {
                        Thread.currentThread().interrupt();
                        promise.reject("SEARCHCHATS_INTERRUPTED", "Interrupted while fetching chat details");
                        return;
                    }
                    promise.resolve(joinJsonArray(out));
                }).start();
                return;
            }
            // fallback: return whatever responded
            promise.resolve(gson.toJson(resp));
        });
    } catch (Exception e) {
        promise.reject("SEARCHCHATS_EXCEPTION", e.getMessage());
    }
}


    @Override
    @ReactMethod
    public void getChatHistory(double chatId, double fromMessageId, double limitArg, double offsetArg, Promise promise) {
        int limit = (int) limitArg;
        int offset = (int) offsetArg;
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.GetChatHistory request = new TdApi.GetChatHistory(
                    (long) chatId,
                    (long) fromMessageId,
                    offset,
                    limit,
                    false
            );

            sendRequest(c, request, promise, object -> {
                if (object instanceof TdApi.Messages) {
                    TdApi.Messages messages = (TdApi.Messages) object;
                    WritableArray resultArray = Arguments.createArray();

                    for (TdApi.Message message : messages.messages) {
                        WritableMap messageMap = Arguments.createMap();
                        String json = gson.toJson(message);
                        messageMap.putString("raw_json", json);
                        resultArray.pushMap(messageMap);
                    }

                    promise.resolve(resultArray);
                } else {
                    promise.reject("NO_MESSAGES", "No messages returned");
                }
            });
        } catch (Exception e) {
            promise.reject("ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void downloadFile(double fileIdArg, ReadableMap options, Promise promise) {
        int fileId = (int) fileIdArg;
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            double priority = optionNumber(options, "priority", 1);
            boolean synchronous = optionBoolean(options, "synchronous", true);
            double offset = optionNumber(options, "offset", 0);
            double limit = optionNumber(options, "limit", 0);
            if (priority < 1 || priority > 32) {
                rejectInvalidInput(promise, "options.priority must be between 1 and 32");
                return;
            }
            // synchronous (the default): TDLib answers when the download has
            // finished, failed or been canceled. No timeout, so large files
            // can finish. Otherwise it answers once the download has started
            // and progress comes as updateFile.
            TdApi.DownloadFile request = new TdApi.DownloadFile(
                fileId,
                (int) priority,
                (long) offset,
                (long) limit,
                synchronous
            );
            // {raw: <file JSON>} in both modes, as before.
            sendRequest(c, request, promise, resolveRaw(promise));
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("DOWNLOAD_ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void downloadFileByRemoteId(String remoteId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(remoteId)) {
                rejectInvalidInput(promise, "remoteId must be a non-empty string");
                return;
            }

            TdApi.GetRemoteFile getFileRequest = new TdApi.GetRemoteFile(remoteId, null);
            sendRequest(c, getFileRequest, promise, object -> {
                if (object instanceof TdApi.File) {
                    int fileId = ((TdApi.File) object).id;
                    TdApi.DownloadFile downloadRequest = new TdApi.DownloadFile(fileId, 1, 0, 0, true);
                    sendRequest(c, downloadRequest, promise, resolveRaw(promise));
                } else {
                    promise.reject("RESOLVE_FAILED", "Could not resolve file by remote id");
                }
            });
        } catch (Exception e) {
            promise.reject("DOWNLOAD_ERROR", e.getMessage());
        }
    }

    public class TdlibProbeModule extends ReactContextBaseJavaModule {
  private final ReactApplicationContext reactContext;

  public TdlibProbeModule(ReactApplicationContext reactContext) {
    super(reactContext);
    this.reactContext = reactContext;
  }

  @NonNull
  @Override
  public String getName() {
    return "TdlibProbe";
  }

  /**
   * Checks if Android can read basic metadata (duration) from the given local path.
   * Returns Promise.resolve(true) if playable, otherwise false.
   * path should be an absolute filesystem path (like /data/data/...)
   */
  @ReactMethod
  public void isPlayable(String path, Promise promise) {
    try {
      if (path == null || path.length() == 0) {
        promise.resolve(false);
        return;
      }

      MediaMetadataRetriever retriever = new MediaMetadataRetriever();
      try {
        // If path contains file://, strip it for local files
        String realPath = path.startsWith("file://") ? path.substring(7) : path;
        retriever.setDataSource(realPath);
        String duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION);
        retriever.release();
        promise.resolve(duration != null && duration.length() > 0);
      } catch (Exception e) {
        try { retriever.release(); } catch (Exception ignored) {}
        promise.resolve(false);
      }
    } catch (Exception ex) {
      promise.resolve(false);
    }
  }
}

    @Override
    @ReactMethod
    public void cancelDownloadFile(double fileIdArg, boolean onlyIfPending, Promise promise) {
        int fileId = (int) fileIdArg;
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.CancelDownloadFile request = new TdApi.CancelDownloadFile(fileId, onlyIfPending);
            sendRequest(c, request, promise, resolveRaw(promise));
        } catch (Exception e) {
            promise.reject("CANCEL_DOWNLOAD_ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void cancelDownloadByRemoteId(String remoteFileId, boolean onlyIfPending, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(remoteFileId)) {
                rejectInvalidInput(promise, "remoteFileId must be a non-empty string");
                return;
            }

            // Resolve the remote id to a TDLib file id first.
            TdApi.GetRemoteFile getReq = new TdApi.GetRemoteFile(remoteFileId, null);
            sendRequest(c, getReq, promise, getFileResult -> {
                int tdFileId = getFileResult instanceof TdApi.File ? ((TdApi.File) getFileResult).id : 0;
                if (tdFileId != 0) {
                    TdApi.CancelDownloadFile cancelReq = new TdApi.CancelDownloadFile(tdFileId, onlyIfPending);
                    sendRequest(c, cancelReq, promise, cancelRes -> {
                        WritableMap result = rawResult(cancelRes);
                        result.putInt("tdFileId", tdFileId);
                        result.putString("remoteFileId", remoteFileId);
                        promise.resolve(result);
                    });
                } else {
                    // No TDLib file id, so there is nothing to cancel.
                    WritableMap result = rawResult(getFileResult);
                    result.putString("error", "NO_TD_FILE_ID");
                    result.putString("message", "GetRemoteFile returned file with id=0; cannot cancel by tdFileId.");
                    promise.resolve(result);
                }
            });
        } catch (Exception e) {
            promise.reject("CANCEL_BY_REMOTE_THROW", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getFile(double fileIdArg, Promise promise) {
        int fileId = (int) fileIdArg;
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            sendRequest(c, new TdApi.GetFile(fileId), promise, resolveRaw(promise));
        } catch (Exception e) {
            promise.reject("GET_FILE_ERROR", e.getMessage());
        }
    }

    // Default send options. The reply goes into SendMessage.replyTo, never here.
    private static TdApi.MessageSendOptions defaultSendOptions() {
        return new TdApi.MessageSendOptions(
            null,   // suggestedPostInfo
            false,  // disableNotification
            false,  // fromBackground
            false,  // protectContent
            false,  // allowPaidBroadcast
            0L,     // paidMessageStarCount
            false,  // updateOrderOfInstalledStickerSets
            null,   // schedulingState
            0L,     // effectId
            0,      // sendingId
            false   // onlyPreview
        );
    }

    private static TdApi.InputMessageReplyTo replyToMessage(double replyToMessageId) {
        return replyToMessageId > 0
            ? new TdApi.InputMessageReplyToMessage((long) replyToMessageId, null, 0, "")
            : null;
    }

@Override
@ReactMethod
public void sendMessage(double chatId, String text, double replyToMessageId, Promise promise) {
    try {
        Client c = requireClient(promise);
        if (c == null) return;
        if (text == null || text.isEmpty()) {
            rejectInvalidInput(promise, "text must be a non-empty string");
            return;
        }

        TdApi.InputMessageText input = new TdApi.InputMessageText(
            new TdApi.FormattedText(text, null),
            null,
            false
        );

        TdApi.SendMessage request = new TdApi.SendMessage(
            (long) chatId,
            null,   // MessageTopic (null = normal chat)
            replyToMessage(replyToMessageId),
            defaultSendOptions(),
            null,
            input
        );

        sendRequest(c, request, promise, resolveRaw(promise));
    } catch (Exception e) {
        promise.reject("SEND_ERROR", e);
    }
}

    @Override
    @ReactMethod
    public void getMessage(double chatId, double messageId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            // Only reads the message; viewMessages marks messages read.
            TdApi.GetMessage request = new TdApi.GetMessage((long) chatId, (long) messageId);
            sendRequest(c, request, promise, resolveRaw(promise));
        } catch (Exception e) {
            promise.reject("GET_MESSAGE_ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void openChat(double chatId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            long chatIdLong = (long) chatId;

            // TDLib handles a client's requests in order, so getChat sent after
            // the openChat result already sees the opened chat.
            sendRequest(c, new TdApi.OpenChat(chatIdLong), promise, ignored ->
                sendRequest(c, new TdApi.GetChat(chatIdLong), promise, resolveRaw(promise)));
        } catch (Exception e) {
            promise.reject("OPEN_CHAT_ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void closeChat(double chatId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            sendRequest(c, new TdApi.CloseChat((long) chatId), promise, result -> {
                WritableMap res = Arguments.createMap();
                res.putBoolean("success", true);
                promise.resolve(res);
            });
        } catch (Exception e) {
            promise.reject("CLOSE_CHAT_ERROR", e.getMessage());
        }
}


    @Override
    @ReactMethod
    public void getAddedReactions(double chatId, double messageId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.GetMessageAddedReactions addedReactionsRequest = new TdApi.GetMessageAddedReactions(
                (long) chatId,
                (long) messageId,
                null,   // all reaction types
                "",     // first page
                50      // at most 50 reactions
            );

            sendRequest(c, addedReactionsRequest, promise, resolveRaw(promise));
        } catch (Exception e) {
            promise.reject("GET_ADDED_REACTIONS_ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getChat(double chatId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            sendRequest(c, new TdApi.GetChat((long) chatId), promise, resolveRaw(promise));
        } catch (Exception e) {
            promise.reject("GET_CHAT_ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getSupergroup(double supergroupId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            sendRequest(c, new TdApi.GetSupergroup((long) supergroupId), promise, resolveRaw(promise));
        } catch (Exception e) {
            promise.reject("GET_SUPERGROUP_ERROR", e.getMessage());
        }
    }


    @Override
    @ReactMethod
    public void joinChat(double chatId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            sendRequest(c, new TdApi.JoinChat((long) chatId), promise, resolveRaw(promise));
        } catch (Exception e) {
            promise.reject("JOIN_CHAT_ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void leaveChat(double chatId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            sendRequest(c, new TdApi.LeaveChat((long) chatId), promise, resolveRaw(promise));
        } catch (Exception e) {
            promise.reject("LEAVE_CHAT_ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getChatMember(double chatId, double userId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.MessageSender user = new TdApi.MessageSenderUser((long) userId);
            TdApi.GetChatMember request = new TdApi.GetChatMember((long) chatId, user);
            sendRequest(c, request, promise, resolveRaw(promise));
        } catch (Exception e) {
            promise.reject("GET_CHAT_MEMBER_ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getMessageThread(double chatId, double messageId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.GetMessageThread request = new TdApi.GetMessageThread((long) chatId, (long) messageId);
            sendRequest(c, request, promise, resolveRaw(promise));
        } catch (Exception e) {
            promise.reject("GET_MESSAGE_THREAD_ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getMessageThreadHistory(double chatId, double messageThreadId, double fromMessageId, double offsetArg, double limitArg, Promise promise) {
        int offset = (int) offsetArg;
        int limit = (int) limitArg;
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            // The offset goes to TDLib unchanged, as on iOS; TDLib rejects
            // values it does not accept.
            TdApi.GetMessageThreadHistory request = new TdApi.GetMessageThreadHistory(
                (long) chatId,
                (long) messageThreadId,
                (long) fromMessageId,
                offset,
                Math.max(limit, 1)
            );

            sendRequest(c, request, promise, resolveRaw(promise));
        } catch (Exception e) {
            promise.reject("GET_THREAD_HISTORY_ERROR", e.getMessage());
        }
    }

    // TDLib 1.8.71 rejects these filters in getChatMessagePosition.
    private static final Set<String> UNSUPPORTED_POSITION_FILTERS = new HashSet<>(java.util.Arrays.asList(
        "searchMessagesFilterEmpty",
        "searchMessagesFilterUnreadMention",
        "searchMessagesFilterUnreadReaction",
        "searchMessagesFilterUnreadPollVote",
        "searchMessagesFilterFailedToSend"
    ));

    @Override
    @ReactMethod
    public void getChatMessagePosition(double chatId, double messageId, double threadId, String filter, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(filter)) {
                rejectInvalidInput(promise,
                    "filter must be a SearchMessagesFilter type, e.g. \"searchMessagesFilterPhotoAndVideo\"");
                return;
            }
            if (UNSUPPORTED_POSITION_FILTERS.contains(filter)) {
                rejectInvalidInput(promise, filter + " is not supported by getChatMessagePosition; "
                    + "use another filter, e.g. \"searchMessagesFilterPhotoAndVideo\"");
                return;
            }

            TdApi.SearchMessagesFilter searchFilter;
            try {
                com.google.gson.JsonObject filterJson = new com.google.gson.JsonObject();
                filterJson.addProperty("@type", filter);
                searchFilter = TdLibJson.fromJson(filterJson.toString(), TdApi.SearchMessagesFilter.class);
            } catch (TdLibJson.InvalidRequestException e) {
                rejectInvalidInput(promise, "Unknown filter " + filter
                    + "; use a SearchMessagesFilter type, e.g. \"searchMessagesFilterPhotoAndVideo\"");
                return;
            }

            TdApi.MessageTopic topic =
                threadId != 0
                    ? new TdApi.MessageTopicForum((int) threadId) // MUST be int
                    : null;

            TdApi.GetChatMessagePosition request =
                new TdApi.GetChatMessagePosition(
                    (long) chatId,
                    topic,
                    searchFilter,
                    (long) messageId
                );

            sendRequest(c, request, promise, object -> {
                WritableMap result = rawResult(object);
                if (object instanceof TdApi.Count) {
                    result.putInt("count", ((TdApi.Count) object).count);
                }
                promise.resolve(result);
            });
        } catch (Exception e) {
            promise.reject("GET_MESSAGE_POSITION_ERROR", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void viewMessages(double chatId, ReadableArray messageIds, boolean forceRead, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (messageIds == null) {
                rejectInvalidInput(promise, "messageIds must be an array");
                return;
            }

            TdApi.ViewMessages view = new TdApi.ViewMessages(
                (long) chatId,
                toLongArray(messageIds),
                new TdApi.MessageSourceChatHistory(), // user viewed messages inside the chat
                forceRead
            );

            sendRequest(c, view, promise, resolveJson(promise));
        } catch (Exception e) {
            promise.reject("VIEW_MESSAGES_ERROR", e.getMessage());
        }
    }

@Override
@ReactMethod
public void addComment(double chatId, double threadId, double replyToMessageId, String text, Promise promise) {
    try {
        Client c = requireClient(promise);
        if (c == null) return;
        if (text == null || text.isEmpty()) {
            rejectInvalidInput(promise, "text must be a non-empty string");
            return;
        }

        TdApi.InputMessageText content = new TdApi.InputMessageText(
            new TdApi.FormattedText(text, null),
            null,
            true
        );

        TdApi.MessageTopic topic = threadId != 0
            ? new TdApi.MessageTopicForum((int) threadId)
            : null;

        TdApi.SendMessage sendMessage = new TdApi.SendMessage(
            (long) chatId,
            topic,
            replyToMessage(replyToMessageId),
            defaultSendOptions(),
            null,
            content
        );

        sendRequest(c, sendMessage, promise, result -> {
            if (result instanceof TdApi.Message) {
                promise.resolve(gson.toJson(result));
            } else {
                promise.reject("SEND_FAILED", gson.toJson(result));
            }
        });

    } catch (Exception e) {
        promise.reject("ADD_COMMENT_ERROR", e);
    }
}


    @Override
    @ReactMethod
    public void addChannelComment(
        double chatId,
        double messageThreadId,
        double replyToMessageId,
        String text,
        Promise promise
    ) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (messageThreadId <= 0) {
                promise.reject("ADD_CHANNEL_COMMENT_ERROR", "messageThreadId must be a positive message thread id");
                return;
            }
            if (text == null || text.isEmpty()) {
                rejectInvalidInput(promise, "text must be a non-empty string");
                return;
            }

            TdApi.InputMessageText content = new TdApi.InputMessageText(
                new TdApi.FormattedText(text, null),
                null,
                true
            );

            TdApi.SendMessage sendMessage = new TdApi.SendMessage(
                (long) chatId,
                new TdApi.MessageTopicThread((long) messageThreadId),
                replyToMessage(replyToMessageId),
                null,
                null,
                content
            );

            sendRequest(c, sendMessage, promise, result -> {
                if (result instanceof TdApi.Message) {
                    promise.resolve(gson.toJson(result));
                } else {
                    promise.reject("SEND_FAILED", gson.toJson(result));
                }
            });
        } catch (Exception e) {
            promise.reject("ADD_CHANNEL_COMMENT_ERROR", e.getMessage());
        }
    }

        @Override
        @ReactMethod
        public void deleteComment(double chatId, double messageId, Promise promise) {
            try {
                Client c = requireClient(promise);
                if (c == null) return;

                TdApi.DeleteMessages deleteMessages = new TdApi.DeleteMessages(
                    (long) chatId,
                    new long[]{ (long) messageId },
                    true  // revoke for everyone (delete for all)
                );

                sendRequest(c, deleteMessages, promise, result -> {
                    if (result instanceof TdApi.Ok) {
                        promise.resolve(true);
                    } else {
                        promise.reject("DELETE_FAILED", gson.toJson(result));
                    }
                });
            } catch (Exception e) {
                promise.reject("DELETE_COMMENT_ERROR", e.getMessage());
            }
        }

        @Override
        @ReactMethod
        public void deleteMessages(double chatId, ReadableArray messageIds, boolean revoke, Promise promise) {
            try {
                Client c = requireClient(promise);
                if (c == null) return;
                if (messageIds == null) {
                    rejectInvalidInput(promise, "messageIds must be an array");
                    return;
                }

                TdApi.DeleteMessages deleteMessages = new TdApi.DeleteMessages(
                    (long) chatId,
                    toLongArray(messageIds),
                    revoke
                );

                sendRequest(c, deleteMessages, promise, result -> {
                    if (result instanceof TdApi.Ok) {
                        promise.resolve(true);
                    } else {
                        promise.reject("DELETE_MESSAGES_FAILED", "Unexpected response from TDLib");
                    }
                });
            } catch (Exception e) {
                promise.reject("DELETE_MESSAGES_ERROR", e.getMessage());
            }
        }




   @Override
   @ReactMethod
   public void echoToJs(ReadableMap message) {
        WritableMap result = Arguments.createMap();
        result.putMap("payload", message);
        result.putString("type", "EchoFromJava");

        reactContext
            .getJSModule(DeviceEventManagerModule.RCTDeviceEventEmitter.class)
            .emit("tdlib-update", result);
    }

    // Required to support EventEmitter in JS
    @Override
    @ReactMethod
    public void addListener(String eventName) {}
    @Override
    @ReactMethod
    public void removeListeners(double count) {}


    @Override
    @ReactMethod
    public void loadChats(double limitArg, Promise promise) {
        int limit = (int) limitArg;
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.LoadChats request = new TdApi.LoadChats(null, limit);
            c.send(request, object -> {
                // Error 404 means we've reached the end of the chat list
                if (object instanceof TdApi.Error && ((TdApi.Error) object).code == 404) {
                    promise.resolve("No more chats to load");
                } else if (!rejectIfError(object, promise)) {
                    promise.resolve("Chats loaded successfully");
                }
            });
        } catch (Exception e) {
            promise.reject("LOAD_CHATS_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getChats(double limitArg, Promise promise) {
        int limit = (int) limitArg;
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.GetChats request = new TdApi.GetChats(null, limit);
            sendRequest(c, request, promise, object -> {
                if (!(object instanceof TdApi.Chats)) {
                    promise.reject("GET_CHATS_UNEXPECTED_RESPONSE", "Unexpected response from TDLib");
                    return;
                }
                TdApi.Chats chats = (TdApi.Chats) object;
                long[] ids = chats.chatIds != null ? chats.chatIds : new long[0];

                if (ids.length == 0) {
                    promise.resolve("[]");
                    return;
                }

                final String[] results = new String[ids.length];
                final CountDownLatch latch = new CountDownLatch(ids.length);

                for (int i = 0; i < ids.length; i++) {
                    final int index = i;
                    c.send(new TdApi.GetChat(ids[i]), chatObj -> {
                        try {
                            if (chatObj instanceof TdApi.Chat) {
                                results[index] = gson.toJson(chatObj);
                            }
                        } catch (Exception ignored) {
                        } finally {
                            latch.countDown();
                        }
                    });
                }

                new Thread(() -> {
                    try {
                        boolean completed = latch.await(10, TimeUnit.SECONDS);
                        if (!completed) {
                            promise.reject("GET_CHATS_TIMEOUT",
                                "Timed out waiting for chat details (" + latch.getCount() + " remaining)");
                            return;
                        }
                        promise.resolve(joinJsonArray(results));
                    } catch (InterruptedException e) {
                        Thread.currentThread().interrupt();
                        promise.reject("GET_CHATS_INTERRUPTED", e.getMessage());
                    }
                }).start();
            });
        } catch (Exception e) {
            promise.reject("GET_CHATS_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getOption(String name, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(name)) {
                rejectInvalidInput(promise, "name must be a non-empty string");
                return;
            }

            sendRequest(c, new TdApi.GetOption(name), promise, object -> {
                if (object instanceof TdApi.OptionValueString) {
                    promise.resolve(((TdApi.OptionValueString) object).value);
                } else if (object instanceof TdApi.OptionValueInteger) {
                    promise.resolve(String.valueOf(((TdApi.OptionValueInteger) object).value));
                } else if (object instanceof TdApi.OptionValueBoolean) {
                    // "true" / "false", the same on iOS.
                    promise.resolve(String.valueOf(((TdApi.OptionValueBoolean) object).value));
                } else if (object instanceof TdApi.OptionValueEmpty) {
                    promise.resolve(null);
                } else {
                    promise.resolve(gson.toJson(object));
                }
            });
        } catch (Exception e) {
            promise.reject("GET_OPTION_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void setOption(String name, ReadableMap value, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(name)) {
                rejectInvalidInput(promise, "name must be a non-empty string");
                return;
            }
            if (value == null) {
                rejectInvalidInput(promise, "value must be an object with type and value");
                return;
            }

            String type = value.hasKey("type") && value.getType("type") == ReadableType.String
                ? value.getString("type")
                : null;
            boolean hasValue = value.hasKey("value") && !value.isNull("value");
            ReadableType valueType = hasValue ? value.getType("value") : ReadableType.Null;

            TdApi.OptionValue optionValue;
            if ("string".equals(type)) {
                if (valueType != ReadableType.String) {
                    rejectInvalidInput(promise, "value.value must be a string");
                    return;
                }
                optionValue = new TdApi.OptionValueString(value.getString("value"));
            } else if ("integer".equals(type)) {
                if (valueType != ReadableType.Number) {
                    rejectInvalidInput(promise, "value.value must be a number");
                    return;
                }
                optionValue = new TdApi.OptionValueInteger((long) value.getDouble("value"));
            } else if ("boolean".equals(type)) {
                // iOS takes any NSNumber, so 1/0 work here too.
                if (valueType == ReadableType.Boolean) {
                    optionValue = new TdApi.OptionValueBoolean(value.getBoolean("value"));
                } else if (valueType == ReadableType.Number) {
                    optionValue = new TdApi.OptionValueBoolean(value.getDouble("value") != 0);
                } else {
                    rejectInvalidInput(promise, "value.value must be a boolean");
                    return;
                }
            } else if ("empty".equals(type)) {
                optionValue = new TdApi.OptionValueEmpty();
            } else {
                promise.reject("INVALID_OPTION_TYPE", "type must be one of: string, integer, boolean, empty");
                return;
            }

            sendRequest(c, new TdApi.SetOption(name, optionValue), promise,
                object -> promise.resolve("Option set successfully"));
        } catch (Exception e) {
            promise.reject("SET_OPTION_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void addMessageReaction(double chatId, double messageId, String emoji, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(emoji)) {
                rejectInvalidInput(promise, "emoji must be a non-empty string");
                return;
            }

            TdApi.AddMessageReaction request = new TdApi.AddMessageReaction(
                    (long) chatId,
                    (long) messageId,
                    new TdApi.ReactionTypeEmoji(emoji),
                    false,  // isBig
                    false   // updateRecentReactions
            );

            sendRequest(c, request, promise, object -> {
                if (object instanceof TdApi.Ok) {
                    promise.resolve("Reaction added successfully");
                } else {
                    promise.reject("ADD_REACTION_FAILED", gson.toJson(object));
                }
            });
        } catch (Exception e) {
            promise.reject("ERROR", e.getMessage());
        }
    }



    @Override
    @ReactMethod
    public void removeMessageReaction(double chatId, double messageId, String emoji, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(emoji)) {
                rejectInvalidInput(promise, "emoji must be a non-empty string");
                return;
            }

            TdApi.RemoveMessageReaction request = new TdApi.RemoveMessageReaction(
                    (long) chatId,
                    (long) messageId,
                    new TdApi.ReactionTypeEmoji(emoji)
            );

            sendRequest(c, request, promise, object -> {
                if (object instanceof TdApi.Ok) {
                    promise.resolve("Reaction removed successfully");
                } else {
                    promise.reject("REMOVE_REACTION_FAILED", gson.toJson(object));
                }
            });
        } catch (Exception e) {
            promise.reject("ERROR", e.getMessage());
        }
    }



    // ==================== Media, editing, forwarding ====================
    // These resolve with TDLib's result as a JSON string, like invoke.

    // Sends `content` like sendMessage: no topic, the reply from
    // options.replyToMessageId, default send options.
    private void sendContent(Client c, double chatId, ReadableMap options, TdApi.InputMessageContent content, Promise promise) {
        TdApi.SendMessage request = new TdApi.SendMessage(
            (long) chatId,
            null,   // topicId
            replyToMessage(optionNumber(options, "replyToMessageId", 0)),
            defaultSendOptions(),
            null,   // replyMarkup
            content
        );
        sendRequest(c, request, promise, resolveJson(promise));
    }

    @Override
    @ReactMethod
    public void sendPhoto(double chatId, String path, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(path)) {
                rejectInvalidInput(promise, "path must be a non-empty string");
                return;
            }

            TdApi.InputPhoto photo = new TdApi.InputPhoto(
                new TdApi.InputFileLocal(path),
                null,       // thumbnail
                null,       // video (live photo)
                new int[0], // addedStickerFileIds
                (int) optionNumber(options, "width", 0),
                (int) optionNumber(options, "height", 0)
            );
            TdApi.InputMessagePhoto content = new TdApi.InputMessagePhoto(
                photo,
                plainText(optionString(options, "caption")),
                false,  // showCaptionAboveMedia
                null,   // selfDestructType
                optionBoolean(options, "hasSpoiler", false)
            );
            sendContent(c, chatId, options, content, promise);
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("SEND_PHOTO_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void sendVideo(double chatId, String path, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(path)) {
                rejectInvalidInput(promise, "path must be a non-empty string");
                return;
            }

            TdApi.InputVideo video = new TdApi.InputVideo(
                new TdApi.InputFileLocal(path),
                null,       // thumbnail
                null,       // cover
                0,          // startTimestamp
                new int[0], // addedStickerFileIds
                (int) optionNumber(options, "duration", 0),
                (int) optionNumber(options, "width", 0),
                (int) optionNumber(options, "height", 0),
                optionBoolean(options, "supportsStreaming", false)
            );
            TdApi.InputMessageVideo content = new TdApi.InputMessageVideo(
                video,
                plainText(optionString(options, "caption")),
                false,  // showCaptionAboveMedia
                null,   // selfDestructType
                optionBoolean(options, "hasSpoiler", false)
            );
            sendContent(c, chatId, options, content, promise);
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("SEND_VIDEO_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void sendDocument(double chatId, String path, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(path)) {
                rejectInvalidInput(promise, "path must be a non-empty string");
                return;
            }

            TdApi.InputDocument document = new TdApi.InputDocument(
                new TdApi.InputFileLocal(path),
                null,   // thumbnail
                optionBoolean(options, "disableContentTypeDetection", false)
            );
            TdApi.InputMessageDocument content = new TdApi.InputMessageDocument(
                document,
                plainText(optionString(options, "caption"))
            );
            sendContent(c, chatId, options, content, promise);
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("SEND_DOCUMENT_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void sendVoiceNote(double chatId, String path, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(path)) {
                rejectInvalidInput(promise, "path must be a non-empty string");
                return;
            }

            TdApi.InputVoiceNote voiceNote = new TdApi.InputVoiceNote(
                new TdApi.InputFileLocal(path),
                (int) optionNumber(options, "duration", 0),
                new byte[0]  // no waveform
            );
            TdApi.InputMessageVoiceNote content = new TdApi.InputMessageVoiceNote(
                voiceNote,
                plainText(optionString(options, "caption")),
                null    // selfDestructType
            );
            sendContent(c, chatId, options, content, promise);
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("SEND_VOICE_NOTE_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void editMessageText(double chatId, double messageId, String text, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(text)) {
                rejectInvalidInput(promise, "text must be a non-empty string");
                return;
            }

            TdApi.InputMessageText content = new TdApi.InputMessageText(
                new TdApi.FormattedText(text, null),
                null,   // linkPreviewOptions
                false   // clearDraft
            );
            TdApi.EditMessageText request = new TdApi.EditMessageText(
                (long) chatId,
                (long) messageId,
                null,   // replyMarkup
                content
            );
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (Exception e) {
            promise.reject("EDIT_MESSAGE_TEXT_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void editMessageCaption(double chatId, double messageId, String caption, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            // "" removes the caption; only a missing value is invalid.
            if (caption == null) {
                rejectInvalidInput(promise, "caption must be a string");
                return;
            }

            TdApi.EditMessageCaption request = new TdApi.EditMessageCaption(
                (long) chatId,
                (long) messageId,
                null,   // replyMarkup
                plainText(caption), // null removes the caption
                false   // showCaptionAboveMedia
            );
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (Exception e) {
            promise.reject("EDIT_MESSAGE_CAPTION_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void forwardMessages(double chatId, double fromChatId, ReadableArray messageIds, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            long[] ids = messageIdArray(messageIds);
            if (ids == null) {
                rejectInvalidInput(promise, "messageIds must be a non-empty array of numbers");
                return;
            }

            TdApi.ForwardMessages request = new TdApi.ForwardMessages(
                (long) chatId,
                null,   // topicId
                (long) fromChatId,
                ids,
                defaultSendOptions(),
                optionBoolean(options, "sendCopy", false),
                optionBoolean(options, "removeCaption", false)
            );
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("FORWARD_MESSAGES_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void pinChatMessage(double chatId, double messageId, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.PinChatMessage request = new TdApi.PinChatMessage(
                (long) chatId,
                (long) messageId,
                optionBoolean(options, "disableNotification", false),
                optionBoolean(options, "onlyForSelf", false)
            );
            sendRequest(c, request, promise, object -> promise.resolve(true));
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("PIN_CHAT_MESSAGE_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void unpinChatMessage(double chatId, double messageId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.UnpinChatMessage request = new TdApi.UnpinChatMessage((long) chatId, (long) messageId);
            sendRequest(c, request, promise, object -> promise.resolve(true));
        } catch (Exception e) {
            promise.reject("UNPIN_CHAT_MESSAGE_EXCEPTION", e.getMessage());
        }
    }

    private static final String CHAT_ACTION_NAMES =
        "typing, recordingVideo, uploadingVideo, recordingVoiceNote, uploadingVoiceNote, uploadingPhoto, "
        + "uploadingDocument, choosingSticker, choosingLocation, choosingContact, cancel";

    // The uploading actions start at progress 0. Null for an unknown name.
    private static TdApi.ChatAction chatAction(String name) {
        if (name == null) {
            return null;
        }
        switch (name) {
            case "typing": return new TdApi.ChatActionTyping();
            case "recordingVideo": return new TdApi.ChatActionRecordingVideo();
            case "uploadingVideo": return new TdApi.ChatActionUploadingVideo(0);
            case "recordingVoiceNote": return new TdApi.ChatActionRecordingVoiceNote();
            case "uploadingVoiceNote": return new TdApi.ChatActionUploadingVoiceNote(0);
            case "uploadingPhoto": return new TdApi.ChatActionUploadingPhoto(0);
            case "uploadingDocument": return new TdApi.ChatActionUploadingDocument(0);
            case "choosingSticker": return new TdApi.ChatActionChoosingSticker();
            case "choosingLocation": return new TdApi.ChatActionChoosingLocation();
            case "choosingContact": return new TdApi.ChatActionChoosingContact();
            case "cancel": return new TdApi.ChatActionCancel();
            default: return null;
        }
    }

    @Override
    @ReactMethod
    public void sendChatAction(double chatId, String action, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            // Never null: TDLib reads a null action as "cancel".
            TdApi.ChatAction chatAction = chatAction(action);
            if (chatAction == null) {
                rejectInvalidInput(promise, "action must be one of: " + CHAT_ACTION_NAMES);
                return;
            }

            TdApi.SendChatAction request = new TdApi.SendChatAction(
                (long) chatId,
                null,   // topicId
                "",     // businessConnectionId
                chatAction
            );
            sendRequest(c, request, promise, object -> promise.resolve(true));
        } catch (Exception e) {
            promise.reject("SEND_CHAT_ACTION_EXCEPTION", e.getMessage());
        }
    }

    // ==================== Search and forum topics ====================

    private static final String SEARCH_FILTER_PREFIX = "searchMessagesFilter";
    private static final String SEARCH_FILTER_NAMES =
        "empty, animation, audio, document, photo, poll, video, voiceNote, photoAndVideo, url, chatPhoto, "
        + "videoNote, voiceAndVideoNote, mention, unreadMention, unreadReaction, unreadPollVote, failedToSend, pinned";

    // A SearchMessagesFilter by name: "photo", "Photo" or
    // "searchMessagesFilterPhoto", as on iOS. Null for an unknown name.
    private static TdApi.SearchMessagesFilter searchFilter(String name) {
        if (isEmpty(name)) {
            return null;
        }
        String type = name.startsWith(SEARCH_FILTER_PREFIX)
            ? name
            : SEARCH_FILTER_PREFIX + Character.toUpperCase(name.charAt(0)) + name.substring(1);
        switch (type) {
            case "searchMessagesFilterEmpty": return new TdApi.SearchMessagesFilterEmpty();
            case "searchMessagesFilterAnimation": return new TdApi.SearchMessagesFilterAnimation();
            case "searchMessagesFilterAudio": return new TdApi.SearchMessagesFilterAudio();
            case "searchMessagesFilterDocument": return new TdApi.SearchMessagesFilterDocument();
            case "searchMessagesFilterPhoto": return new TdApi.SearchMessagesFilterPhoto();
            case "searchMessagesFilterPoll": return new TdApi.SearchMessagesFilterPoll();
            case "searchMessagesFilterVideo": return new TdApi.SearchMessagesFilterVideo();
            case "searchMessagesFilterVoiceNote": return new TdApi.SearchMessagesFilterVoiceNote();
            case "searchMessagesFilterPhotoAndVideo": return new TdApi.SearchMessagesFilterPhotoAndVideo();
            case "searchMessagesFilterUrl": return new TdApi.SearchMessagesFilterUrl();
            case "searchMessagesFilterChatPhoto": return new TdApi.SearchMessagesFilterChatPhoto();
            case "searchMessagesFilterVideoNote": return new TdApi.SearchMessagesFilterVideoNote();
            case "searchMessagesFilterVoiceAndVideoNote": return new TdApi.SearchMessagesFilterVoiceAndVideoNote();
            case "searchMessagesFilterMention": return new TdApi.SearchMessagesFilterMention();
            case "searchMessagesFilterUnreadMention": return new TdApi.SearchMessagesFilterUnreadMention();
            case "searchMessagesFilterUnreadReaction": return new TdApi.SearchMessagesFilterUnreadReaction();
            case "searchMessagesFilterUnreadPollVote": return new TdApi.SearchMessagesFilterUnreadPollVote();
            case "searchMessagesFilterFailedToSend": return new TdApi.SearchMessagesFilterFailedToSend();
            case "searchMessagesFilterPinned": return new TdApi.SearchMessagesFilterPinned();
            default: return null;
        }
    }

    @Override
    @ReactMethod
    public void searchChatMessages(double chatId, String query, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            double fromMessageId = optionNumber(options, "fromMessageId", 0);
            double offset = optionNumber(options, "offset", 0);
            int limit = optionLimit(options, 50, 100);
            String filterName = optionString(options, "filter");
            TdApi.SearchMessagesFilter filter = null;
            if (filterName != null) {
                filter = searchFilter(filterName);
                if (filter == null) {
                    rejectInvalidInput(promise, "options.filter must be a SearchMessagesFilter name, "
                        + "such as photo or searchMessagesFilterPhoto: " + SEARCH_FILTER_NAMES);
                    return;
                }
            }

            // An empty query is valid, for example with a filter to list
            // media. TDLib itself rejects a non-empty query with the
            // unreadMention, unreadReaction and unreadPollVote filters.
            TdApi.SearchChatMessages request = new TdApi.SearchChatMessages(
                (long) chatId,
                null,   // topicId: all topics
                query != null ? query : "",
                null,   // senderId: any sender
                (long) fromMessageId,
                (int) offset,
                limit,
                filter
            );
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("SEARCH_CHAT_MESSAGES_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getForumTopics(double chatId, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            String query = optionString(options, "query");
            TdApi.GetForumTopics request = new TdApi.GetForumTopics(
                (long) chatId,
                query != null ? query : "",
                0L,     // iconCustomEmojiId: any icon
                false,  // excludeOpen
                false,  // excludeClosed
                (int) optionNumber(options, "offsetDate", 0),
                (long) optionNumber(options, "offsetMessageId", 0),
                (int) optionNumber(options, "offsetForumTopicId", 0),
                optionLimit(options, 100, 100)
            );
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("GET_FORUM_TOPICS_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getForumTopicHistory(double chatId, double forumTopicId, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.GetForumTopicHistory request = new TdApi.GetForumTopicHistory(
                (long) chatId,
                (int) forumTopicId,
                (long) optionNumber(options, "fromMessageId", 0),
                (int) optionNumber(options, "offset", 0),
                optionLimit(options, 50, 100)
            );
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("GET_FORUM_TOPIC_HISTORY_EXCEPTION", e.getMessage());
        }
    }

    // Same set as NSCharacterSet.whitespaceAndNewlineCharacterSet on iOS:
    // Unicode separators (Zs/Zl/Zp), U+0009..U+000D and U+0085.
    // String.trim() strips only chars <= U+0020; strip() needs API 30+.
    private static boolean isBlank(String s) {
        for (int i = 0; i < s.length(); ) {
            int cp = s.codePointAt(i);
            if (!Character.isSpaceChar(cp) && !(cp >= 0x09 && cp <= 0x0D) && cp != 0x85) {
                return false;
            }
            i += Character.charCount(cp);
        }
        return true;
    }

    // The topic icon colors TDLib accepts (ForumTopicIcon, createForumTopic).
    private static final int[] FORUM_TOPIC_COLORS = {
        0x6FB9F0, 0xFFD67E, 0xCB86DB, 0x8EEE98, 0xFF93B2, 0xFB6F5F
    };

    @Override
    @ReactMethod
    public void createForumTopic(double chatId, String name, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            // Blank names are rejected too, as iOS TdLibNonBlankString.
            if (name == null || isBlank(name)) {
                rejectInvalidInput(promise, "name must be a non-empty string");
                return;
            }
            // Without iconColor the icon is left out and Telegram picks the color.
            double color = optionNumber(options, "iconColor", -1);
            TdApi.ForumTopicIcon icon = null;
            if (!isMissing(options, "iconColor")) {
                boolean allowed = false;
                for (int allowedColor : FORUM_TOPIC_COLORS) {
                    if (color == allowedColor) {
                        allowed = true;
                        break;
                    }
                }
                if (!allowed) {
                    rejectInvalidInput(promise, "options.iconColor must be one of 0x6FB9F0, 0xFFD67E, 0xCB86DB, "
                        + "0x8EEE98, 0xFF93B2, 0xFB6F5F");
                    return;
                }
                icon = new TdApi.ForumTopicIcon((int) color, 0L);
            }

            TdApi.CreateForumTopic request = new TdApi.CreateForumTopic(
                (long) chatId,
                name,
                false,  // isNameImplicit
                icon
            );
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("CREATE_FORUM_TOPIC_EXCEPTION", e.getMessage());
        }
    }

    // ==================== Albums, members, links, notifications ====================

    private static final String ALBUM_ITEM_TYPES = "photo, video, document, audio";

    // An album item as sendPhoto, sendVideo and sendDocument build their
    // content. Throws InvalidOptionException for a malformed item.
    private static TdApi.InputMessageContent albumItem(ReadableArray items, int i) {
        String prefix = "items[" + i + "].";
        if (items.getType(i) != ReadableType.Map) {
            throw new InvalidOptionException("items[" + i + "] must be an object");
        }
        ReadableMap item = items.getMap(i);
        String type = isMissing(item, "type") || item.getType("type") != ReadableType.String
            ? null : item.getString("type");
        // Type first, then path, then the rest: same order as iOS.
        if (type == null || !(type.equals("photo") || type.equals("video")
                || type.equals("document") || type.equals("audio"))) {
            throw new InvalidOptionException(prefix + "type must be one of: " + ALBUM_ITEM_TYPES);
        }
        String path =isMissing(item, "path") || item.getType("path") != ReadableType.String
            ? null : item.getString("path");
        if (isEmpty(path)) {
            throw new InvalidOptionException(prefix + "path must be a non-empty string");
        }
        TdApi.FormattedText caption = plainText(fieldString(item, prefix, "caption"));
        int width = (int) fieldNumber(item, prefix, "width", 0);
        int height = (int) fieldNumber(item, prefix, "height", 0);
        int duration = (int) fieldNumber(item, prefix, "duration", 0);
        TdApi.InputFile file = new TdApi.InputFileLocal(path);

        switch (type) {
            case "photo":
                return new TdApi.InputMessagePhoto(
                    new TdApi.InputPhoto(
                        file,
                        null,       // thumbnail
                        null,       // video (live photo)
                        new int[0], // addedStickerFileIds
                        width,
                        height
                    ),
                    caption,
                    false,  // showCaptionAboveMedia
                    null,   // selfDestructType
                    false   // hasSpoiler
                );
            case "video":
                return new TdApi.InputMessageVideo(
                    new TdApi.InputVideo(
                        file,
                        null,       // thumbnail
                        null,       // cover
                        0,          // startTimestamp
                        new int[0], // addedStickerFileIds
                        duration,
                        width,
                        height,
                        false       // supportsStreaming
                    ),
                    caption,
                    false,  // showCaptionAboveMedia
                    null,   // selfDestructType
                    false   // hasSpoiler
                );
            case "document":
                return new TdApi.InputMessageDocument(
                    new TdApi.InputDocument(
                        file,
                        null,   // thumbnail
                        false   // disableContentTypeDetection
                    ),
                    caption
                );
            case "audio":
                return new TdApi.InputMessageAudio(
                    new TdApi.InputAudio(
                        file,
                        null,   // albumCoverThumbnail
                        duration,
                        "",     // title: TDLib reads it from the file
                        ""      // performer
                    ),
                    caption
                );
            default: // unreachable: type is checked above
                throw new InvalidOptionException(prefix + "type must be one of: " + ALBUM_ITEM_TYPES);
        }
    }

    // TDLib itself rejects documents or audio mixed with other kinds.
    @Override
    @ReactMethod
    public void sendMessageAlbum(double chatId, ReadableArray items, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (items == null || items.size() < 2 || items.size() > 10) {
                rejectInvalidInput(promise, "items must be an array of 2 to 10 objects");
                return;
            }
            TdApi.InputMessageContent[] contents = new TdApi.InputMessageContent[items.size()];
            for (int i = 0; i < contents.length; i++) {
                contents[i] = albumItem(items, i);
            }

            TdApi.SendMessageAlbum request = new TdApi.SendMessageAlbum(
                (long) chatId,
                null,   // topicId
                replyToMessage(optionNumber(options, "replyToMessageId", 0)),
                defaultSendOptions(),
                contents
            );
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("SEND_MESSAGE_ALBUM_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getChatAdministrators(double chatId, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            sendRequest(c, new TdApi.GetChatAdministrators((long) chatId), promise, resolveJson(promise));
        } catch (Exception e) {
            promise.reject("GET_CHAT_ADMINISTRATORS_EXCEPTION", e.getMessage());
        }
    }

    private static final String SUPERGROUP_MEMBERS_FILTER_NAMES =
        "recent, contacts, administrators, search, restricted, banned, mention, bots";

    // Null for an unknown name. Filters without a query ignore it.
    private static TdApi.SupergroupMembersFilter supergroupMembersFilter(String name, String query) {
        switch (name) {
            case "recent": return new TdApi.SupergroupMembersFilterRecent();
            case "contacts": return new TdApi.SupergroupMembersFilterContacts(query);
            case "administrators": return new TdApi.SupergroupMembersFilterAdministrators();
            case "search": return new TdApi.SupergroupMembersFilterSearch(query);
            case "restricted": return new TdApi.SupergroupMembersFilterRestricted(query);
            case "banned": return new TdApi.SupergroupMembersFilterBanned(query);
            case "mention": return new TdApi.SupergroupMembersFilterMention(query, null); // topicId: none
            case "bots": return new TdApi.SupergroupMembersFilterBots();
            default: return null;
        }
    }

    @Override
    @ReactMethod
    public void getSupergroupMembers(double supergroupId, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            String filterName = optionString(options, "filter");
            String query = optionString(options, "query");
            int offset = (int) optionNumber(options, "offset", 0);
            int limit = optionLimit(options, 200, 200);
            TdApi.SupergroupMembersFilter filter = supergroupMembersFilter(
                filterName != null ? filterName : "recent",
                query != null ? query : ""
            );
            if (filter == null) {
                rejectInvalidInput(promise, "options.filter must be one of: " + SUPERGROUP_MEMBERS_FILTER_NAMES);
                return;
            }

            TdApi.GetSupergroupMembers request = new TdApi.GetSupergroupMembers(
                (long) supergroupId,
                filter,
                offset,
                limit
            );
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("GET_SUPERGROUP_MEMBERS_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getMessageLink(double chatId, double messageId, ReadableMap options, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;

            TdApi.GetMessageLink request = new TdApi.GetMessageLink(
                (long) chatId,
                (long) messageId,
                (int) optionNumber(options, "mediaTimestamp", 0),
                0,      // checklistTaskId
                "",     // pollOptionId
                optionBoolean(options, "forAlbum", false),
                optionBoolean(options, "inMessageThread", false)
            );
            sendRequest(c, request, promise, resolveJson(promise));
        } catch (InvalidOptionException e) {
            rejectInvalidInput(promise, e.getMessage());
        } catch (Exception e) {
            promise.reject("GET_MESSAGE_LINK_EXCEPTION", e.getMessage());
        }
    }

    @Override
    @ReactMethod
    public void getMessageLinkInfo(String url, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (isEmpty(url)) {
                rejectInvalidInput(promise, "url must be a non-empty string");
                return;
            }

            sendRequest(c, new TdApi.GetMessageLinkInfo(url), promise, resolveJson(promise));
        } catch (Exception e) {
            promise.reject("GET_MESSAGE_LINK_INFO_EXCEPTION", e.getMessage());
        }
    }

    // Changes only the mute time: reads the chat's current notification
    // settings and keeps every other field as it is.
    // 0 unmutes; TDLib treats more than 366 days as forever.
    @Override
    @ReactMethod
    public void muteChat(double chatId, double muteForSeconds, Promise promise) {
        try {
            Client c = requireClient(promise);
            if (c == null) return;
            if (Double.isNaN(muteForSeconds) || Double.isInfinite(muteForSeconds) || muteForSeconds < 0) {
                rejectInvalidInput(promise, "muteForSeconds must be a finite number >= 0");
                return;
            }
            long chatIdLong = (long) chatId;
            int muteFor = (int) muteForSeconds; // saturates at int32 max

            sendRequest(c, new TdApi.GetChat(chatIdLong), promise, object -> {
                TdApi.ChatNotificationSettings current = object instanceof TdApi.Chat
                    ? ((TdApi.Chat) object).notificationSettings
                    : null;
                if (current == null) {
                    promise.reject("MUTE_CHAT_EXCEPTION", "Chat has no notification settings");
                    return;
                }
                TdApi.ChatNotificationSettings settings = new TdApi.ChatNotificationSettings(
                    false,  // useDefaultMuteFor
                    muteFor,
                    current.useDefaultSound,
                    current.soundId,
                    current.useDefaultShowPreview,
                    current.showPreview,
                    current.useDefaultMuteStories,
                    current.muteStories,
                    current.useDefaultStorySound,
                    current.storySoundId,
                    current.useDefaultShowStoryPoster,
                    current.showStoryPoster,
                    current.useDefaultDisablePinnedMessageNotifications,
                    current.disablePinnedMessageNotifications,
                    current.useDefaultDisableMentionNotifications,
                    current.disableMentionNotifications
                );
                sendRequest(c, new TdApi.SetChatNotificationSettings(chatIdLong, settings), promise,
                    result -> promise.resolve(true));
            });
        } catch (Exception e) {
            promise.reject("MUTE_CHAT_EXCEPTION", e.getMessage());
        }
    }

    // =================================== Helpers ========================================

    // Throws IllegalArgumentException for missing or malformed input.
    private TdApi.SetTdlibParameters buildTdlibParameters(ReadableMap parameters) {
        if (parameters == null) {
            throw new IllegalArgumentException("parameters must be an object");
        }
        String apiId = readString(parameters, "api_id");
        String apiHash = readString(parameters, "api_hash");
        if (isEmpty(apiId) || isEmpty(apiHash)) {
            throw new IllegalArgumentException("api_id and api_hash must be provided");
        }

        TdApi.SetTdlibParameters tdlibParameters = new TdApi.SetTdlibParameters();
        try {
            // apiId is an int here. iOS passes the string on and TDLib
            // rejects a non-number; Java has to reject it before sending.
            tdlibParameters.apiId = Integer.parseInt(apiId.trim());
        } catch (NumberFormatException e) {
            throw new IllegalArgumentException("api_id must be an integer");
        }
        tdlibParameters.apiHash = apiHash;
        // Optional storage parameters, as on iOS. Absent ones keep the old
        // defaults and an empty database_directory means the default too.
        // A wrong type throws InvalidOptionException: INVALID_INPUT.
        String databaseDirectory = fieldString(parameters, "", "database_directory");
        tdlibParameters.databaseDirectory = isEmpty(databaseDirectory)
            ? getReactApplicationContext().getFilesDir().getAbsolutePath() + "/tdlib"
            : databaseDirectory;
        String filesDirectory = fieldString(parameters, "", "files_directory");
        if (filesDirectory != null) {
            tdlibParameters.filesDirectory = filesDirectory;
        }
        String encryptionKey = fieldString(parameters, "", "database_encryption_key");
        if (encryptionKey != null) {
            byte[] key = TdLibJson.decodeBase64(encryptionKey);
            if (key == null) {
                throw new InvalidOptionException("database_encryption_key must be a base64 string");
            }
            tdlibParameters.databaseEncryptionKey = key;
        }
        tdlibParameters.useFileDatabase = fieldBoolean(parameters, "", "use_file_database", true);
        tdlibParameters.useChatInfoDatabase =
            fieldBoolean(parameters, "", "use_chat_info_database", false);
        tdlibParameters.useMessageDatabase = fieldBoolean(parameters, "", "use_message_database", true);
        tdlibParameters.useSecretChats = fieldBoolean(parameters, "", "use_secret_chats", true);
        tdlibParameters.systemLanguageCode = optString(parameters, "system_language_code", "en");
        tdlibParameters.deviceModel = optString(parameters, "device_model", "React Native");
        tdlibParameters.systemVersion = optString(parameters, "system_version", "1.0");
        tdlibParameters.applicationVersion = optString(parameters, "application_version", "1.0");
        tdlibParameters.useTestDc = readBoolean(parameters, "use_test_dc");
        return tdlibParameters;
    }

    // A non-empty string, else `fallback`, as iOS TdLibNonEmptyString ?: default.
    private static String optString(ReadableMap map, String key, String fallback) {
        if (!map.hasKey(key) || map.isNull(key) || map.getType(key) != ReadableType.String) {
            return fallback;
        }
        String value = map.getString(key);
        return isEmpty(value) ? fallback : value;
    }

    // A boolean or a number, like iOS boolValue on an NSNumber; anything
    // else is false, as on iOS.
    private static boolean readBoolean(ReadableMap map, String key) {
        if (!map.hasKey(key) || map.isNull(key)) {
            return false;
        }
        ReadableType type = map.getType(key);
        if (type == ReadableType.Boolean) {
            return map.getBoolean(key);
        }
        if (type == ReadableType.Number) {
            return map.getDouble(key) != 0;
        }
        return false;
    }
}
