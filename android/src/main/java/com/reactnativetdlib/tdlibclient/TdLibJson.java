package com.reactnativetdlib.tdlibclient;

import com.google.gson.FieldNamingPolicy;
import com.google.gson.Gson;
import com.google.gson.GsonBuilder;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParseException;
import com.google.gson.JsonParser;
import com.google.gson.JsonSerializationContext;
import com.google.gson.JsonSerializer;
import com.google.gson.TypeAdapter;
import com.google.gson.TypeAdapterFactory;
import com.google.gson.reflect.TypeToken;
import com.google.gson.stream.JsonReader;
import com.google.gson.stream.JsonToken;
import com.google.gson.stream.JsonWriter;

import android.util.Base64;

import org.drinkless.tdlib.TdApi;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.lang.reflect.Modifier;
import java.lang.reflect.Type;
import java.math.BigDecimal;
import java.util.HashMap;
import java.util.Map;
import java.util.regex.Pattern;

/**
 * Gson configured to match TDLib's native JSON shape:
 *  - snake_case field names
 *  - every TdApi.Object gets an "@type" property with the lowercase-first-letter class name
 *  - reading abstract TdApi types resolves the concrete subclass from "@type";
 *    a concrete type checks "@type" when it is given
 *  - reading int32/int64 requires an exact integer in range (a number or a numeric string)
 *  - reading bytes accepts a base64 string (TDLib JSON) or an array of numbers
 *
 * Gives platform parity with iOS, which uses TDLib's native JSON directly.
 */
public final class TdLibJson {
    private TdLibJson() {}

    public static final Gson GSON = new GsonBuilder()
        .setFieldNamingPolicy(FieldNamingPolicy.LOWER_CASE_WITH_UNDERSCORES)
        .registerTypeHierarchyAdapter(TdApi.Object.class, new TdApiSerializer())
        .registerTypeAdapterFactory(new TdApiAbstractTypeFactory())
        .registerTypeAdapter(byte[].class, new BytesAdapter())
        .registerTypeAdapter(int.class, new IntegerAdapter(false))
        .registerTypeAdapter(Integer.class, new IntegerAdapter(false))
        .registerTypeAdapter(long.class, new IntegerAdapter(true))
        .registerTypeAdapter(Long.class, new IntegerAdapter(true))
        .disableHtmlEscaping()
        .create();

    /**
     * A request that does not match the TDLib schema: a missing, unknown,
     * abstract or misplaced "@type", or a value of the wrong type. Callers
     * reject it as INVALID_INPUT.
     */
    public static final class InvalidRequestException extends IllegalArgumentException {
        InvalidRequestException(String message) {
            super(message);
        }

        InvalidRequestException(String message, Throwable cause) {
            super(message, cause);
        }
    }

    /**
     * Reads a JS request map ({"@type": "getChat", ...}) as a TdApi.Function.
     * "@extra" is dropped: the module owns request correlation.
     */
    public static TdApi.Function toFunction(Map<String, Object> request) {
        if (request == null) {
            throw new InvalidRequestException("request must be an object with a string \"@type\"");
        }
        Object type = request.get("@type");
        if (!(type instanceof String) || ((String) type).isEmpty()) {
            throw new InvalidRequestException("request must be an object with a string \"@type\"");
        }
        Map<String, Object> copy = new HashMap<>(request);
        copy.remove("@extra");
        String json;
        try {
            json = GSON.toJson(copy);
        } catch (IllegalArgumentException e) {
            // Gson refuses NaN and Infinity, which JSON cannot carry.
            throw new InvalidRequestException("Could not parse TDLib request: NaN or Infinity is not a valid number", e);
        }
        return fromJson(json, TdApi.Function.class);
    }

    /**
     * Reads `json` as `type`. Anything that does not fit the schema throws
     * InvalidRequestException.
     */
    public static <T extends TdApi.Object> T fromJson(String json, Class<T> type) {
        T result;
        try {
            result = GSON.fromJson(json, type);
        } catch (InvalidRequestException e) {
            throw e;
        } catch (JsonParseException | IllegalArgumentException e) {
            // Gson wraps the useful message (e.g. "Expected an int but was STRING ... path $.chat_id").
            String detail = e.getCause() != null ? e.getCause().getMessage() : e.getMessage();
            throw new InvalidRequestException("Could not parse TDLib request: " + detail, e);
        }
        if (result == null) {
            throw new InvalidRequestException("Expected a TDLib object of type " + typeName(type.getSimpleName()));
        }
        return result;
    }

    public static String toJson(Object obj) {
        if (obj == null) return "null";
        return GSON.toJson(obj);
    }

    /**
     * Like toJson, plus the caller's "@extra", which TDLib's JSON interface
     * echoes back in the result of a request. Used for td_json_client_receive.
     */
    public static String toJsonWithExtra(Object obj, Object extra) {
        if (extra == null) return toJson(obj);
        JsonElement tree = GSON.toJsonTree(obj);
        if (!tree.isJsonObject()) return GSON.toJson(tree);
        // JS numbers arrive as Double; send 7 back as 7, not 7.0.
        if (extra instanceof Double) {
            double d = (Double) extra;
            if (d == Math.rint(d) && Math.abs(d) < 0x1p53) {
                extra = (long) d;
            }
        }
        tree.getAsJsonObject().add("@extra", GSON.toJsonTree(extra));
        return GSON.toJson(tree);
    }

    private static final class TdApiSerializer implements JsonSerializer<TdApi.Object> {
        // Inner Gson: snake_case + this serializer disabled (to avoid recursion on the top object).
        // For nested TdApi.Object values, Gson re-invokes this serializer via context.serialize.
        private static final Gson INNER = new GsonBuilder()
            .setFieldNamingPolicy(FieldNamingPolicy.LOWER_CASE_WITH_UNDERSCORES)
            .disableHtmlEscaping()
            .create();

        @Override
        public JsonElement serialize(TdApi.Object src, Type type, JsonSerializationContext ctx) {
            if (src == null) return null;
            // Serialize fields via a plain Gson, then splice in @type, plus recursively
            // enrich any nested JsonObjects whose source value was a TdApi.Object.
            JsonElement tree = INNER.toJsonTree(src);
            if (tree.isJsonObject()) {
                JsonObject obj = tree.getAsJsonObject();
                JsonObject out = new JsonObject();
                out.addProperty("@type", typeName(src.getClass().getSimpleName()));
                for (Map.Entry<String, JsonElement> e : obj.entrySet()) {
                    out.add(e.getKey(), e.getValue());
                }
                // nested enrichment
                enrich(src, out);
                return out;
            }
            return tree;
        }

        /**
         * Walk reflective fields of the TdApi object; for each field whose runtime value is a
         * TdApi.Object, replace the JsonObject at the corresponding JSON key with its serialized
         * form (which in turn goes through this serializer — @type injected, recurses).
         */
        private void enrich(TdApi.Object src, JsonObject out) {
            java.lang.reflect.Field[] fields = src.getClass().getFields();
            for (java.lang.reflect.Field f : fields) {
                Object v;
                try {
                    v = f.get(src);
                } catch (IllegalAccessException ignored) {
                    continue;
                }
                if (v == null) continue;
                String jsonKey = snakeCase(f.getName());
                if (v instanceof TdApi.Object) {
                    out.add(jsonKey, serialize((TdApi.Object) v, null, null));
                } else if (v instanceof TdApi.Object[]) {
                    TdApi.Object[] arr = (TdApi.Object[]) v;
                    com.google.gson.JsonArray ja = new com.google.gson.JsonArray();
                    for (TdApi.Object item : arr) {
                        if (item == null) {
                            ja.add(com.google.gson.JsonNull.INSTANCE);
                        } else {
                            ja.add(serialize(item, null, null));
                        }
                    }
                    out.add(jsonKey, ja);
                }
            }
        }
    }

    /**
     * For abstract TdApi types, picks the concrete subclass at read time using the @type
     * discriminator. Mirrors the iOS path, where TDLib's own JSON parser dispatches by @type.
     * A JSON null reads as null (TDLib's default value); any other value that does not
     * name a concrete subclass throws InvalidRequestException, so a typo never turns
     * into a silent null. Concrete types use Gson's reflection adapter after an optional
     * "@type" is checked against the declared class, as TDLib does.
     */
    private static final class TdApiAbstractTypeFactory implements TypeAdapterFactory {
        @Override
        public <T> TypeAdapter<T> create(Gson gson, TypeToken<T> typeToken) {
            Class<? super T> raw = typeToken.getRawType();
            if (!TdApi.Object.class.isAssignableFrom(raw)) return null;

            final TypeAdapter<T> delegate = gson.getDelegateAdapter(this, typeToken);
            if (!Modifier.isAbstract(raw.getModifiers())) {
                return concreteAdapter(raw, delegate);
            }
            return new TypeAdapter<T>() {
                @Override
                public void write(JsonWriter out, T value) throws IOException {
                    // The serialization side is handled by the TdApi.Object hierarchy
                    // serializer; for that path Gson never asks our factory to write.
                    // The delegate is here for completeness if the factory ever fires.
                    delegate.write(out, value);
                }

                @Override
                public T read(JsonReader in) throws IOException {
                    JsonElement el = JsonParser.parseReader(in);
                    if (el.isJsonNull()) return null;
                    String expected = typeName(raw.getSimpleName());
                    if (!el.isJsonObject()) {
                        throw new InvalidRequestException(
                            "Expected a TDLib object of type " + expected + ", got " + describe(el));
                    }
                    JsonObject obj = el.getAsJsonObject();
                    Class<?> concrete = concreteClass(obj.get("@type"), raw);
                    @SuppressWarnings("unchecked")
                    TypeAdapter<T> concreteAdapter =
                        (TypeAdapter<T>) gson.getAdapter(TypeToken.get(concrete));
                    return concreteAdapter.fromJsonTree(obj);
                }
            };
        }

        // Checks an optional "@type" on a concrete type, then reads it reflectively.
        // Writes go to the delegate (the TdApi.Object serializer), so output is unchanged.
        private static <T> TypeAdapter<T> concreteAdapter(Class<?> raw, TypeAdapter<T> delegate) {
            return new TypeAdapter<T>() {
                @Override
                public void write(JsonWriter out, T value) throws IOException {
                    delegate.write(out, value);
                }

                @Override
                public T read(JsonReader in) throws IOException {
                    JsonElement el = JsonParser.parseReader(in);
                    if (el.isJsonObject()) {
                        JsonElement typeEl = el.getAsJsonObject().get("@type");
                        if (typeEl != null && !typeEl.isJsonNull()) {
                            checkConcreteType(typeEl, raw);
                        }
                    }
                    return delegate.fromJsonTree(el);
                }
            };
        }

        private static void checkConcreteType(JsonElement typeEl, Class<?> declared) {
            if (!typeEl.isJsonPrimitive() || !typeEl.getAsJsonPrimitive().isString()) {
                throw new InvalidRequestException("\"@type\" must be a string, got " + describe(typeEl));
            }
            String name = typeEl.getAsString();
            String expected = typeName(declared.getSimpleName());
            if (name.equals(expected)) return;
            if (findClass(name) == null) {
                throw new InvalidRequestException("Unknown TDLib type: " + name);
            }
            throw new InvalidRequestException(
                "TDLib type " + name + " cannot be used where a " + expected + " is expected");
        }

        // The concrete subclass of `base` that `typeEl` names, or throws.
        private static Class<?> concreteClass(JsonElement typeEl, Class<?> base) {
            boolean function = base == TdApi.Function.class;
            String expected = typeName(base.getSimpleName());
            if (typeEl == null || typeEl.isJsonNull()) {
                throw new InvalidRequestException("Missing \"@type\" for a TDLib " + expected);
            }
            if (!typeEl.isJsonPrimitive() || !typeEl.getAsJsonPrimitive().isString()) {
                throw new InvalidRequestException("\"@type\" must be a string, got " + describe(typeEl));
            }
            String name = typeEl.getAsString();
            Class<?> concrete = findClass(name);
            if (function && (concrete == null
                    || !base.isAssignableFrom(concrete)
                    || Modifier.isAbstract(concrete.getModifiers()))) {
                throw new InvalidRequestException("Unknown TDLib function: " + name);
            }
            if (concrete == null) {
                throw new InvalidRequestException("Unknown TDLib type: " + name);
            }
            if (!base.isAssignableFrom(concrete)) {
                throw new InvalidRequestException(
                    "TDLib type " + name + " cannot be used where a " + expected + " is expected");
            }
            // An abstract class would map back to this factory and recurse forever.
            if (Modifier.isAbstract(concrete.getModifiers())) {
                throw new InvalidRequestException(
                    "TDLib type " + name + " is abstract; pass one of its subtypes");
            }
            return concrete;
        }

        // TdApi$<Name> for a TDLib type name such as "getChat"; null if there is none.
        private static Class<?> findClass(String name) {
            if (name.isEmpty() || !Character.isLowerCase(name.charAt(0))) return null;
            for (int i = 0; i < name.length(); i++) {
                if (!Character.isLetterOrDigit(name.charAt(i))) return null;
            }
            String className = "org.drinkless.tdlib.TdApi$"
                + Character.toUpperCase(name.charAt(0))
                + name.substring(1);
            try {
                return Class.forName(className, false, TdApi.class.getClassLoader());
            } catch (ClassNotFoundException e) {
                return null;
            }
        }
    }

    private static final Pattern BASE64 = Pattern.compile("[A-Za-z0-9+/]*={0,2}");
    private static final Pattern BASE64_URL = Pattern.compile("[A-Za-z0-9_-]*={0,2}");

    /**
     * Decodes standard or URL-safe base64, padded or not. Returns null for
     * anything else: android.util.Base64 skips characters outside the
     * alphabet, so the text is checked first.
     */
    public static byte[] decodeBase64(String text) {
        if (text == null) {
            return null;
        }
        boolean urlSafe = BASE64_URL.matcher(text).matches();
        if (!urlSafe && !BASE64.matcher(text).matches()) {
            return null;
        }
        boolean padded = text.endsWith("=");
        int data = text.length() - (text.endsWith("==") ? 2 : padded ? 1 : 0);
        if ((padded && text.length() % 4 != 0) || data % 4 == 1) {
            return null;
        }
        try {
            return Base64.decode(text, urlSafe ? Base64.URL_SAFE : Base64.DEFAULT);
        } catch (IllegalArgumentException e) {
            return null;
        }
    }

    /**
     * Reads bytes as TDLib JSON writes them, a base64 string, or as an array of
     * numbers (-128..255), which Android accepted before. Writes an array of
     * numbers, as before; the output side is unchanged.
     */
    private static final class BytesAdapter extends TypeAdapter<byte[]> {

        @Override
        public void write(JsonWriter out, byte[] value) throws IOException {
            if (value == null) {
                out.nullValue();
                return;
            }
            out.beginArray();
            for (byte b : value) {
                out.value(b);
            }
            out.endArray();
        }

        @Override
        public byte[] read(JsonReader in) throws IOException {
            JsonToken token = in.peek();
            if (token == JsonToken.NULL) {
                in.nextNull();
                return null;
            }
            if (token == JsonToken.STRING) {
                String path = in.getPath();
                byte[] bytes = decodeBase64(in.nextString());
                if (bytes == null) {
                    throw new InvalidRequestException("Invalid base64 in a bytes field at " + path);
                }
                return bytes;
            }
            if (token == JsonToken.BEGIN_ARRAY) {
                ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                in.beginArray();
                while (in.hasNext()) {
                    String path = in.getPath();
                    int value;
                    try {
                        value = in.nextInt();
                    } catch (IllegalStateException | NumberFormatException e) {
                        throw new InvalidRequestException("Expected a byte (number) at " + path);
                    }
                    if (value < Byte.MIN_VALUE || value > 255) {
                        throw new InvalidRequestException("Byte out of range at " + path + ": " + value);
                    }
                    bytes.write(value);
                }
                in.endArray();
                return bytes.toByteArray();
            }
            throw new InvalidRequestException(
                "Expected bytes as a base64 string or an array of numbers at " + in.getPath());
        }
    }

    /**
     * Reads int32/int64 from a number or a numeric string (TDLib JSON writes int64
     * as a string). A fraction or an out-of-range value throws instead of being
     * truncated or wrapped. Writes a plain number, as Gson does.
     */
    private static final class IntegerAdapter extends TypeAdapter<Number> {
        private final boolean int64;

        IntegerAdapter(boolean int64) {
            this.int64 = int64;
        }

        @Override
        public void write(JsonWriter out, Number value) throws IOException {
            if (value == null) {
                out.nullValue();
            } else {
                out.value(value);
            }
        }

        @Override
        public Number read(JsonReader in) throws IOException {
            JsonToken token = in.peek();
            if (token == JsonToken.NULL) {
                in.nextNull();
                return null;
            }
            String path = in.getPath();
            String kind = int64 ? "an int64" : "an int32";
            if (token != JsonToken.NUMBER && token != JsonToken.STRING) {
                throw new InvalidRequestException("Expected " + kind + " at " + path + ", got " + token);
            }
            String text = in.nextString();
            try {
                BigDecimal value = new BigDecimal(text.trim());
                if (int64) return value.longValueExact();
                return value.intValueExact();
            } catch (NumberFormatException | ArithmeticException e) {
                throw new InvalidRequestException("Expected " + kind + " at " + path + ", got " + text);
            }
        }
    }

    // A short description of a JSON value for error messages.
    private static String describe(JsonElement el) {
        if (el.isJsonArray()) return "an array";
        if (el.isJsonObject()) return "an object";
        return el.toString();
    }

    private static String typeName(String className) {
        if (className == null || className.isEmpty()) return className;
        return Character.toLowerCase(className.charAt(0)) + className.substring(1);
    }

    private static String snakeCase(String s) {
        if (s == null || s.isEmpty()) return s;
        StringBuilder sb = new StringBuilder(s.length() + 8);
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (Character.isUpperCase(c)) {
                if (i > 0) sb.append('_');
                sb.append(Character.toLowerCase(c));
            } else {
                sb.append(c);
            }
        }
        return sb.toString();
    }
}
