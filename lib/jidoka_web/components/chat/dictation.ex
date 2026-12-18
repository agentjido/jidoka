defmodule JidokaWeb.Chat.Dictation do
  @moduledoc false

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView

  alias JidokaLink, as: Link

  @doc "Initializes the Chat dictation state and recording limits."
  def mount(socket) do
    %{bytes: bytes} = limits = Link.inference(:dictation_limits)

    socket
    |> assign(:dictation_model, Link.inference(:dictation_model))
    |> assign(:dictation_limits, limits)
    |> assign(:dictation_job, nil)
    |> allow_upload(:dictation,
      accept: ~w(.webm .mp4),
      auto_upload: true,
      max_entries: 1,
      max_file_size: bytes,
      progress: &progress/3
    )
  end

  @doc "Starts a dictation upload for the current Chat draft when the request is valid."
  def begin(socket, %{"id" => id, "draft" => draft, "model" => model, "duration" => duration}) do
    with %{id: room, status: :open} <- socket.assigns.room,
         true <- valid_id?(id) and draft == socket.assigns.post_form[:retry].value,
         true <-
           is_integer(duration) and duration > 0 and
             duration <= socket.assigns.dictation_limits.duration_ms,
         %{model: ^model} <- Link.inference(:dictation_model) do
      job = %{
        id: id,
        draft: draft,
        room: room,
        thread: socket.assigns.thread_id,
        model: model,
        duration: duration,
        phase: :uploading
      }

      {:reply, %{accepted: true}, socket |> cancel() |> assign(:dictation_job, job)}
    else
      _other ->
        {:reply, %{accepted: false},
         assign(socket, :dictation_model, Link.inference(:dictation_model))}
    end
  end

  def begin(socket, _params), do: {:reply, %{accepted: false}, socket}

  @doc "Cancels the dictation job with the supplied ID."
  def cancel(socket, id) do
    case socket.assigns.dictation_job do
      %{id: ^id} -> cancel(socket)
      _other -> socket
    end
  end

  @doc "Cancels the current dictation job and clears its upload."
  def cancel(socket) do
    case socket.assigns.dictation_job do
      %{id: id} ->
        upload = socket.assigns.uploads.dictation

        socket =
          Enum.reduce(upload.entries, socket, fn entry, acc ->
            cancel_upload(acc, :dictation, entry.ref)
          end)

        socket
        |> cancel_async({:dictation, id})
        |> assign(:dictation_job, nil)

      nil ->
        socket
    end
  end

  @doc "Applies the transcription result when it belongs to the active job."
  def finish(socket, id, result) do
    case socket.assigns.dictation_job do
      %{id: ^id} = job ->
        socket = assign(socket, :dictation_job, nil)
        if current_draft?(socket, job), do: deliver(socket, job, result), else: socket

      _other ->
        socket
    end
  end

  defp progress(:dictation, %{done?: false}, socket), do: {:noreply, socket}

  defp progress(:dictation, entry, socket) do
    job = socket.assigns.dictation_job
    recording_id = Path.rootname(entry.client_name)

    case job do
      %{id: ^recording_id, phase: :uploading} ->
        transcribe(socket, entry, job)

      _other ->
        {:noreply, cancel_upload(socket, :dictation, entry.ref)}
    end
  end

  defp transcribe(socket, entry, %{id: recording_id, model: model, duration: duration} = job) do
    case consume_uploaded_entry(socket, entry, fn %{path: path} -> {:ok, File.read(path)} end) do
      {:ok, bytes} ->
        socket = assign(socket, :dictation_job, %{job | phase: :transcribing})

        {:noreply,
         start_async(socket, {:dictation, recording_id}, fn ->
           Link.inference({:transcribe_dictation, model, bytes, duration})
         end)}

      {:error, _reason} ->
        {:noreply, finish(socket, recording_id, {:ok, {:error, :upload_failed}})}
    end
  end

  defp deliver(socket, job, {:ok, {:ok, text}}),
    do: push_event(socket, "jidoka:chat:dictation", %{id: job.id, draft: job.draft, text: text})

  defp deliver(socket, job, result) do
    message =
      case result do
        {:ok, {:error, :no_speech}} ->
          "No speech was detected. Try again or discard the recording."

        {:ok, {:error, :invalid_recording}} ->
          "Jidoka could not read this recording."

        {:ok, {:error, reason}} when reason in [:not_configured, :configuration_changed] ->
          "The transcription model changed. Check Settings and make a new recording."

        _other ->
          "Jidoka could not transcribe the recording."
      end

    push_event(socket, "jidoka:chat:dictation", %{id: job.id, draft: job.draft, error: message})
  end

  defp current_draft?(socket, job) do
    match?(%{id: id, status: :open} when id == job.room, socket.assigns.room) and
      socket.assigns.thread_id == job.thread and
      socket.assigns.post_form[:retry].value == job.draft
  end

  defp valid_id?(id) when is_binary(id) and byte_size(id) == 36,
    do: Regex.match?(~r/\A[0-9a-f-]+\z/, id)

  defp valid_id?(_id), do: false
end
